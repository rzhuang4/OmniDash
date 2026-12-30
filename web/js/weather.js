/**
 * Lightweight Open-Meteo Taiwan weather helper (no API key required).
 * Caches result in localStorage for 10 minutes and degrades gracefully offline.
 */

const CACHE_KEY = "omnidash_weather_cache_v1";
const CACHE_TTL_MS = 10 * 60 * 1000;

const WMO_LABELS_ZH = {
  0: "晴朗",
  1: "大致晴朗",
  2: "局部多雲",
  3: "陰天",
  45: "有霧",
  48: "濃霧",
  51: "毛毛細雨",
  53: "小雨",
  55: "細雨偏強",
  61: "小雨",
  63: "中雨",
  65: "大雨",
  80: "短暫陣雨",
  81: "陣雨",
  82: "強陣雨",
  95: "雷陣雨",
  96: "雷雨伴冰雹",
  99: "強雷雨",
};

export function mapWmoCodeZH(code) {
  return WMO_LABELS_ZH[code] || "多雲";
}

export async function fetchWeather(lat, lon) {
  try {
    const raw = localStorage.getItem(CACHE_KEY);
    if (raw) {
      const cached = JSON.parse(raw);
      if (Date.now() - cached.ts < CACHE_TTL_MS && Math.abs(cached.lat - lat) < 0.15 && Math.abs(cached.lon - lon) < 0.15) {
        return cached.data;
      }
    }
  } catch {
    // Ignore storage issues
  }

  try {
    const url = `https://api.open-meteo.com/v1/forecast?latitude=${lat.toFixed(
      3
    )}&longitude=${lon.toFixed(3)}&current=temperature_2m,weather_code,wind_speed_10m&timezone=Asia%2FTaipei`;
    const res = await fetch(url, { signal: AbortSignal.timeout(4500) });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const json = await res.json();
    const cur = json?.current;
    if (!cur) throw new Error("Empty weather payload");
    const data = {
      tempC: Math.round(cur.temperature_2m),
      windKmh: Math.round(cur.wind_speed_10m),
      code: cur.weather_code,
      labelZH: mapWmoCodeZH(cur.weather_code),
    };
    try {
      localStorage.setItem(CACHE_KEY, JSON.stringify({ ts: Date.now(), lat, lon, data }));
    } catch {
      // Ignore quota errors
    }
    return data;
  } catch {
    return {
      tempC: "--",
      windKmh: "--",
      code: -1,
      labelZH: "離線",
    };
  }
}
