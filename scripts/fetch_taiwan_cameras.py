#!/usr/bin/env python3
"""Fetch, clean, and bundle Taiwan speed camera, interval speed, and tech enforcement data.

Combines:
1. Optional live fetch from Taiwan NPA Open Data Dataset 7320 (`opdadm.moi.gov.tw`)
2. Curated real Taiwan interval speed zones (區間測速) and major tech enforcement spots
Outputs schema-validated JSON consumed offline by `TaiwanSpeedEnforcementEngine`.
"""

import argparse
import csv
import datetime as dt
import io
import json
import math
import sys
import urllib.request
from pathlib import Path
from typing import Any

TW_LAT_MIN, TW_LAT_MAX = 21.8, 25.4
TW_LON_MIN, TW_LON_MAX = 119.3, 122.1

NPA_DATASET_7320_URL = "https://opdadm.moi.gov.tw/api/v1/no-auth/data/dataset/7320"


def in_taiwan_bounds(lat: float, lon: float) -> bool:
    return TW_LAT_MIN <= lat <= TW_LAT_MAX and TW_LON_MIN <= lon <= TW_LON_MAX


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6_371_000.0
    dlat = math.radians(lat2 - lat1)
    dlon = math.radians(lon2 - lon1)
    p1, p2 = math.radians(lat1), math.radians(lat2)
    a = math.sin(dlat / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dlon / 2) ** 2
    return r * 2.0 * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def parse_bearing_hint(direct_text: str) -> tuple[float | None, bool]:
    t = (direct_text or "").strip()
    if "雙向" in t or "双" in t:
        return None, True
    if "北" in t and "南" not in t:
        return 0.0, False
    if "南" in t and "北" not in t:
        return 180.0, False
    if "東" in t and "西" not in t:
        return 90.0, False
    if "西" in t and "東" not in t:
        return 270.0, False
    return None, True


def curated_interval_zones() -> list[dict[str, Any]]:
    """Real major Taiwan interval speed enforcement zones (區間測速)."""
    return [
        {
            "id": "TW-IV-XINHAI-N",
            "name": "辛亥隧道 (往北/市區)",
            "city": "台北市",
            "startLat": 25.0040,
            "startLon": 121.5542,
            "endLat": 25.0092,
            "endLon": 121.5554,
            "lengthMeters": 580.0,
            "speedLimitKmh": 50,
            "bearingDeg": 12.0,
            "isElevated": False,
        },
        {
            "id": "TW-IV-ZIQIANG-N",
            "name": "自強隧道 (往北/故宮)",
            "city": "台北市",
            "startLat": 25.0840,
            "startLon": 121.5501,
            "endLat": 25.0915,
            "endLon": 121.5490,
            "lengthMeters": 860.0,
            "speedLimitKmh": 50,
            "bearingDeg": 352.0,
            "isElevated": False,
        },
        {
            "id": "TW-IV-WANLI-E",
            "name": "萬里隧道 (往萬里)",
            "city": "新北市",
            "startLat": 25.1668,
            "startLon": 121.6933,
            "endLat": 25.1748,
            "endLon": 121.6902,
            "lengthMeters": 950.0,
            "speedLimitKmh": 50,
            "bearingDeg": 340.0,
            "isElevated": False,
        },
        {
            "id": "TW-IV-BEIYI-SE",
            "name": "北宜公路 19K-23.1K (往宜蘭)",
            "city": "新北市",
            "startLat": 24.9410,
            "startLon": 121.6012,
            "endLat": 24.9225,
            "endLon": 121.6240,
            "lengthMeters": 4100.0,
            "speedLimitKmh": 40,
            "bearingDeg": 135.0,
            "isElevated": False,
        },
        {
            "id": "TW-IV-T61-S-XINWU",
            "name": "台61西濱 桃園新屋觀音段 (南下)",
            "city": "桃園市",
            "startLat": 25.0422,
            "startLon": 121.0528,
            "endLat": 25.0020,
            "endLon": 121.0310,
            "lengthMeters": 4700.0,
            "speedLimitKmh": 90,
            "bearingDeg": 205.0,
            "isElevated": True,
        },
        {
            "id": "TW-IV-T61-S-TONGXIAO",
            "name": "台61西濱 苗栗通霄苑裡段 (南下)",
            "city": "苗栗縣",
            "startLat": 24.5135,
            "startLon": 120.6805,
            "endLat": 24.4720,
            "endLon": 120.6530,
            "lengthMeters": 5200.0,
            "speedLimitKmh": 90,
            "bearingDeg": 210.0,
            "isElevated": True,
        },
        {
            "id": "TW-IV-SUHUA-GUANYIN",
            "name": "蘇花改 觀音谷風隧道 (南下)",
            "city": "宜蘭縣",
            "startLat": 24.4165,
            "startLon": 121.8120,
            "endLat": 24.3160,
            "endLon": 121.7660,
            "lengthMeters": 12600.0,
            "speedLimitKmh": 70,
            "bearingDeg": 203.0,
            "isElevated": False,
        },
        {
            "id": "TW-IV-NANHUI-CAOPU",
            "name": "南迴改 草埔森永隧道 (東行)",
            "city": "屏東縣",
            "startLat": 22.2565,
            "startLon": 120.8080,
            "endLat": 22.2885,
            "endLon": 120.8440,
            "lengthMeters": 4600.0,
            "speedLimitKmh": 70,
            "bearingDeg": 48.0,
            "isElevated": False,
        },
    ]


def curated_fixed_and_tech_cameras() -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    fixed = [
        {
            "id": "TW-FX-001", "kind": "fixedSpeed", "city": "台北市", "district": "信義區",
            "address": "市民大道高架東向 建國北路至復興南路", "latitude": 25.0454, "longitude": 121.5442,
            "speedLimitKmh": 60, "bearingDeg": 90.0, "isBidirectional": False, "isElevated": True,
            "enforcementItems": ["超速"],
        },
        {
            "id": "TW-FX-002", "kind": "fixedSpeed", "city": "台北市", "district": "大安區",
            "address": "建國高架橋南向 信義路口", "latitude": 25.0338, "longitude": 121.5376,
            "speedLimitKmh": 70, "bearingDeg": 180.0, "isBidirectional": False, "isElevated": True,
            "enforcementItems": ["超速"],
        },
        {
            "id": "TW-FX-003", "kind": "fixedSpeed", "city": "台北市", "district": "中正區",
            "address": "水源快速道路北向 師大路匝道", "latitude": 25.0195, "longitude": 121.5240,
            "speedLimitKmh": 60, "bearingDeg": 320.0, "isBidirectional": False, "isElevated": True,
            "enforcementItems": ["超速"],
        },
        {
            "id": "TW-FX-004", "kind": "fixedSpeed", "city": "新北市", "district": "板橋區",
            "address": "台64線快速道路東向 17.5K", "latitude": 25.0238, "longitude": 121.4648,
            "speedLimitKmh": 80, "bearingDeg": 70.0, "isBidirectional": False, "isElevated": True,
            "enforcementItems": ["超速"],
        },
        {
            "id": "TW-FX-005", "kind": "fixedSpeed", "city": "桃園市", "district": "蘆竹區",
            "address": "國道1號南向 48.2K 南崁段", "latitude": 25.0485, "longitude": 121.2810,
            "speedLimitKmh": 100, "bearingDeg": 225.0, "isBidirectional": False, "isElevated": False,
            "enforcementItems": ["超速"],
        },
        {
            "id": "TW-FX-006", "kind": "fixedSpeed", "city": "新竹市", "district": "東區",
            "address": "國道1號北向 94.5K 新竹交流道", "latitude": 24.7985, "longitude": 121.0062,
            "speedLimitKmh": 100, "bearingDeg": 20.0, "isBidirectional": False, "isElevated": False,
            "enforcementItems": ["超速"],
        },
        {
            "id": "TW-FX-007", "kind": "fixedSpeed", "city": "台中市", "district": "西屯區",
            "address": "台74線快速道路東向 10.2K 西屯段", "latitude": 24.1780, "longitude": 120.6352,
            "speedLimitKmh": 80, "bearingDeg": 95.0, "isBidirectional": False, "isElevated": True,
            "enforcementItems": ["超速"],
        },
        {
            "id": "TW-FX-008", "kind": "fixedSpeed", "city": "台中市", "district": "南屯區",
            "address": "台灣大道四段 工業區路口", "latitude": 24.1795, "longitude": 120.6174,
            "speedLimitKmh": 60, "bearingDeg": None, "isBidirectional": True, "isElevated": False,
            "enforcementItems": ["超速", "闖紅燈"],
        },
        {
            "id": "TW-FX-009", "kind": "fixedSpeed", "city": "台南市", "district": "永康區",
            "address": "國道1號南向 319.8K 永康段", "latitude": 23.0282, "longitude": 120.2448,
            "speedLimitKmh": 110, "bearingDeg": 190.0, "isBidirectional": False, "isElevated": False,
            "enforcementItems": ["超速"],
        },
        {
            "id": "TW-FX-010", "kind": "fixedSpeed", "city": "高雄市", "district": "左營區",
            "address": "國道10號西向 2.4K 自由路端", "latitude": 22.6816, "longitude": 120.3125,
            "speedLimitKmh": 80, "bearingDeg": 270.0, "isBidirectional": False, "isElevated": True,
            "enforcementItems": ["超速"],
        },
        {
            "id": "TW-FX-011", "kind": "fixedSpeed", "city": "高雄市", "district": "前鎮區",
            "address": "中山四路 凱旋四路口", "latitude": 22.5935, "longitude": 120.3210,
            "speedLimitKmh": 60, "bearingDeg": None, "isBidirectional": True, "isElevated": False,
            "enforcementItems": ["超速", "闖紅燈"],
        },
        {
            "id": "TW-FX-012", "kind": "fixedSpeed", "city": "台北市", "district": "文山區",
            "address": "辛亥路三段 懷恩隧道口", "latitude": 25.0098, "longitude": 121.5558,
            "speedLimitKmh": 50, "bearingDeg": 15.0, "isBidirectional": False, "isElevated": False,
            "enforcementItems": ["超速"],
        },
    ]

    tech = [
        {
            "id": "TW-TE-001", "kind": "techEnforcement", "city": "台北市", "district": "信義區",
            "address": "忠孝東路與基隆路口", "latitude": 25.0410, "longitude": 121.5653,
            "speedLimitKmh": 50, "bearingDeg": None, "isBidirectional": True, "isElevated": False,
            "enforcementItems": ["未禮讓行人", "闖紅燈", "違規轉彎"],
        },
        {
            "id": "TW-TE-002", "kind": "techEnforcement", "city": "台北市", "district": "中正區",
            "address": "市民大道與承德路口", "latitude": 25.0493, "longitude": 121.5162,
            "speedLimitKmh": 50, "bearingDeg": None, "isBidirectional": True, "isElevated": False,
            "enforcementItems": ["不依標線行駛", "闖紅燈"],
        },
        {
            "id": "TW-TE-003", "kind": "techEnforcement", "city": "新北市", "district": "三重區",
            "address": "重新路與三和路口", "latitude": 25.0630, "longitude": 121.4998,
            "speedLimitKmh": 50, "bearingDeg": None, "isBidirectional": True, "isElevated": False,
            "enforcementItems": ["闖紅燈", "未禮讓行人"],
        },
        {
            "id": "TW-TE-004", "kind": "techEnforcement", "city": "台中市", "district": "北區",
            "address": "三民路與五權路口 (一中商圈)", "latitude": 24.1510, "longitude": 120.6836,
            "speedLimitKmh": 50, "bearingDeg": None, "isBidirectional": True, "isElevated": False,
            "enforcementItems": ["闖紅燈", "跨越雙白線", "未禮讓行人"],
        },
        {
            "id": "TW-TE-005", "kind": "techEnforcement", "city": "台南市", "district": "中西區",
            "address": "中華西路與民生路口", "latitude": 22.9978, "longitude": 120.1865,
            "speedLimitKmh": 50, "bearingDeg": None, "isBidirectional": True, "isElevated": False,
            "enforcementItems": ["未依規定轉彎", "闖紅燈"],
        },
        {
            "id": "TW-TE-006", "kind": "techEnforcement", "city": "高雄市", "district": "三民區",
            "address": "博愛一路與同盟路口", "latitude": 22.6462, "longitude": 120.3032,
            "speedLimitKmh": 50, "bearingDeg": None, "isBidirectional": True, "isElevated": False,
            "enforcementItems": ["未禮讓行人", "紅燈越線"],
        },
    ]
    return fixed, tech


def fetch_npa_7320(timeout: float = 12.0) -> list[dict[str, Any]]:
    req = urllib.request.Request(NPA_DATASET_7320_URL, headers={"User-Agent": "OmniDash-DataBuilder/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read().decode("utf-8", errors="ignore")

    records: list[dict[str, Any]] = []
    # Support either JSON or CSV payload returned by opdadm.moi.gov.tw
    stripped = raw.lstrip()
    rows: list[dict[str, Any]] = []
    if stripped.startswith("{") or stripped.startswith("["):
        data = json.loads(raw)
        if isinstance(data, dict):
            rows = data.get("result", {}).get("records", []) or data.get("data", []) or []
        elif isinstance(data, list):
            rows = data
    else:
        reader = csv.DictReader(io.StringIO(raw))
        rows = list(reader)

    for idx, row in enumerate(rows):
        try:
            lat = float(row.get("Latitude") or row.get("latitude") or row.get("緯度") or 0)
            lon = float(row.get("Longitude") or row.get("longitude") or row.get("經度") or 0)
        except (ValueError, TypeError):
            continue
        if not in_taiwan_bounds(lat, lon):
            continue

        try:
            limit = int(float(row.get("limit") or row.get("速限") or 50))
        except (ValueError, TypeError):
            limit = 50
        if limit < 20 or limit > 120:
            limit = 50

        address = str(row.get("Address") or row.get("設置位置") or "").strip()
        city = str(row.get("CityName") or row.get("轄區縣市") or "").strip()
        dept = str(row.get("RegionName") or row.get("分局") or "").strip()
        direct = str(row.get("direct") or row.get("拍攝方向") or "").strip()
        bearing, bidir = parse_bearing_hint(direct)
        is_elevated = any(k in address for k in ("高架", "快速道路", "橋", "台61", "台64", "台65", "台74", "台88"))

        records.append({
            "id": f"NPA-{idx + 1:04d}",
            "kind": "fixedSpeed",
            "city": city or "台灣",
            "district": dept,
            "address": address or "測速執法設置點",
            "latitude": round(lat, 6),
            "longitude": round(lon, 6),
            "speedLimitKmh": limit,
            "bearingDeg": bearing,
            "isBidirectional": bidir,
            "isElevated": is_elevated,
            "enforcementItems": ["超速"],
        })
    return records


def build_database(use_offline_seed: bool, allow_fallback: bool) -> dict[str, Any]:
    seed_fixed, seed_tech = curated_fixed_and_tech_cameras()
    interval_zones = curated_interval_zones()
    source = "curated-offline-seed"
    fixed_cameras = seed_fixed

    if not use_offline_seed:
        try:
            fetched = fetch_npa_7320()
            if len(fetched) >= 50:
                fixed_cameras = fetched
                source = "npa-dataset-7320+curated-interval"
                print(f"[taiwan-db] Fetched {len(fetched)} live NPA 7320 fixed cameras.")
            else:
                print(f"[warn] NPA API returned only {len(fetched)} rows; keeping seed fallback.", file=sys.stderr)
        except Exception as exc:
            if not allow_fallback:
                raise
            print(f"[warn] Live fetch failed ({exc}); using curated offline seed.", file=sys.stderr)

    # Validate bounds strictly
    for pt in fixed_cameras + seed_tech:
        if not in_taiwan_bounds(pt["latitude"], pt["longitude"]):
            raise ValueError(f"Point out of Taiwan bounds: {pt}")
    for z in interval_zones:
        if not (in_taiwan_bounds(z["startLat"], z["startLon"]) and in_taiwan_bounds(z["endLat"], z["endLon"])):
            raise ValueError(f"Interval zone out of Taiwan bounds: {z}")

    return {
        "version": "1.0.0",
        "updatedAt": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "source": source,
        "fixedCameras": fixed_cameras,
        "intervalZones": interval_zones,
        "techEnforcement": seed_tech,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Build Taiwan enforcement JSON database")
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("Apps/OmniDashApp/Resources/taiwan_enforcement_seed.json"),
    )
    parser.add_argument("--offline-seed", action="store_true", help="Build strictly from curated offline seed")
    parser.add_argument("--allow-offline-fallback", action="store_true", help="Fallback to seed if live API unreachable")
    args = parser.parse_args()

    db = build_database(use_offline_seed=args.offline_seed, allow_fallback=args.allow_offline_fallback)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(db, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(
        f"[taiwan-db] Wrote {args.output} "
        f"(fixed={len(db['fixedCameras'])}, interval={len(db['intervalZones'])}, tech={len(db['techEnforcement'])})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
