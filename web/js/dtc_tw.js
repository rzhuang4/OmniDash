/**
 * Offline Traditional Chinese OBD-II DTC knowledge base (55 codes).
 * 1:1 port of Packages/OmniDashCore/Sources/OmniDashCore/OBD/DTCKnowledgeBaseTW.swift
 */

export const DTC_ENTRIES = {
  P0100: { code: "P0100", titleZH: "空氣流量計 (MAF) 電路異常", severity: "caution", adviceZH: "檢查空氣流量計插頭與進氣管是否漏氣或髒污。" },
  P0101: { code: "P0101", titleZH: "空氣流量計訊號範圍異常", severity: "caution", adviceZH: "常見於空氣濾芯過髒或進氣歧管漏氣，可先清潔 MAF 感測器。" },
  P0102: { code: "P0102", titleZH: "空氣流量計訊號過低", severity: "caution", adviceZH: "檢查 MAF 配線與保險絲，可能伴隨怠速不穩。" },
  P0106: { code: "P0106", titleZH: "進氣歧管壓力感測器 (MAP) 異常", severity: "caution", adviceZH: "確認真空管無龜裂脫落，並檢查 MAP 感測器。" },
  P0113: { code: "P0113", titleZH: "進氣溫度感測器訊號過高", severity: "info", adviceZH: "檢查進氣溫度感測器接頭是否鬆脫或斷路。" },
  P0115: { code: "P0115", titleZH: "引擎冷卻水溫感測器異常", severity: "caution", adviceZH: "注意儀表板水溫是否偏高，避免引擎過熱。" },
  P0117: { code: "P0117", titleZH: "冷卻水溫感測器訊號過低", severity: "caution", adviceZH: "可能為線組短路或感測器失效，風扇可能會恆轉。" },
  P0120: { code: "P0120", titleZH: "節氣門位置感測器 (TPS) 異常", severity: "caution", adviceZH: "油門反應可能變鈍，建議清潔節氣門並檢查感測器。" },
  P0128: { code: "P0128", titleZH: "冷卻液溫度低於節溫器調節溫度", severity: "info", adviceZH: "通常是水龜（節溫器）常開卡住，會略為增加油耗。" },
  P0130: { code: "P0130", titleZH: "前含氧感測器 (Bank 1 Sensor 1) 異常", severity: "caution", adviceZH: "混合比控制可能失準，油耗上升，建議檢修含氧感測器。" },
  P0131: { code: "P0131", titleZH: "前含氧感測器電壓過低", severity: "caution", adviceZH: "可能混合比過稀或排氣管前端漏氣。" },
  P0133: { code: "P0133", titleZH: "前含氧感測器反應遲緩", severity: "info", adviceZH: "感測器老化徵兆，可於定期保養時安排更換。" },
  P0134: { code: "P0134", titleZH: "前含氧感測器無訊號", severity: "caution", adviceZH: "檢查含氧感測器插頭與加熱保險絲。" },
  P0135: { code: "P0135", titleZH: "前含氧感測器加熱電路異常", severity: "info", adviceZH: "冷車暖機時間可能拉長，不立即影響短程安全但建議處理。" },
  P0171: { code: "P0171", titleZH: "系統混合比過稀 (Bank 1)", severity: "caution", adviceZH: "常見原因：真空管漏氣、空氣流量計髒污、噴油嘴堵塞或汽油泵壓力不足。" },
  P0172: { code: "P0172", titleZH: "系統混合比過濃 (Bank 1)", severity: "caution", adviceZH: "可能伴隨油耗偏高與排氣汽油味，檢查空氣濾芯與噴油嘴。" },
  P0174: { code: "P0174", titleZH: "系統混合比過稀 (Bank 2)", severity: "caution", adviceZH: "V 型引擎另一側進氣漏氣或供油不足，建議檢查進氣系統。" },
  P0201: { code: "P0201", titleZH: "第 1 缸噴油嘴電路異常", severity: "critical", adviceZH: "可能造成明顯抖動與缺缸，避免高速行駛並儘速檢修。" },
  P0202: { code: "P0202", titleZH: "第 2 缸噴油嘴電路異常", severity: "critical", adviceZH: "可能伴隨引擎抖動，建議檢修噴油嘴與線束。" },
  P0217: { code: "P0217", titleZH: "引擎過熱警告", severity: "critical", adviceZH: "請立即靠邊安全停車熄火降溫，檢查水箱水位與風扇！" },
  P0234: { code: "P0234", titleZH: "渦輪增壓壓力過高", severity: "critical", adviceZH: "避免大腳油門，檢查洩壓閥與增壓管路。" },
  P0299: { code: "P0299", titleZH: "渦輪增壓壓力不足", severity: "caution", adviceZH: "動力會明顯下滑，常見於渦輪管路漏氣或洩壓閥膜片破損。" },
  P0300: { code: "P0300", titleZH: "隨機／多缸點火失火", severity: "critical", adviceZH: "請降低車速避免傷及觸媒轉換器，檢查火星塞、考耳與供油。" },
  P0301: { code: "P0301", titleZH: "第 1 缸點火失火", severity: "critical", adviceZH: "常見原因為第 1 缸點火線圈（考耳）或火星塞故障。" },
  P0302: { code: "P0302", titleZH: "第 2 缸點火失火", severity: "critical", adviceZH: "建議檢修第 2 缸火星塞與考耳，避免劇烈加速。" },
  P0303: { code: "P0303", titleZH: "第 3 缸點火失火", severity: "critical", adviceZH: "建議檢修第 3 缸火星塞與考耳，若燈閃爍請立即減速。" },
  P0304: { code: "P0304", titleZH: "第 4 缸點火失火", severity: "critical", adviceZH: "建議檢修第 4 缸火星塞與考耳。" },
  P0325: { code: "P0325", titleZH: "爆震感測器電路異常", severity: "caution", adviceZH: "引擎電腦會延後點火保護引擎，動力略降，建議檢修。" },
  P0335: { code: "P0335", titleZH: "曲軸位置感測器異常", severity: "critical", adviceZH: "嚴重時可能行駛中熄火或無法發動，建議儘快拖吊檢修。" },
  P0340: { code: "P0340", titleZH: "凸輪軸位置感測器異常", severity: "caution", adviceZH: "可能啟動變困難或加速無力，建議安排檢修。" },
  P0401: { code: "P0401", titleZH: "EGR 廢氣再循環流量不足", severity: "info", adviceZH: "常見為積碳堵塞 EGR 閥，定期清積碳即可改善。" },
  P0420: { code: "P0420", titleZH: "觸媒轉換器效率低於門檻 (Bank 1)", severity: "info", adviceZH: "可正常短程行駛，但驗車排污可能受影響；檢查觸媒與後含氧感測器。" },
  P0430: { code: "P0430", titleZH: "觸媒轉換器效率低於門檻 (Bank 2)", severity: "info", adviceZH: "檢查觸媒轉換器與後含氧感測器健康度。" },
  P0440: { code: "P0440", titleZH: "油氣蒸發回收系統 (EVAP) 異常", severity: "info", adviceZH: "最常見原因：加油後油箱蓋沒轉緊！請先確認油箱蓋。" },
  P0442: { code: "P0442", titleZH: "EVAP 系統微幅漏氣", severity: "info", adviceZH: "檢查油箱蓋橡膠墊圈與活性碳罐管路。" },
  P0455: { code: "P0455", titleZH: "EVAP 系統大量漏氣", severity: "info", adviceZH: "先重新鎖緊油箱蓋並檢查電磁閥。" },
  P0456: { code: "P0456", titleZH: "EVAP 系統極小漏氣", severity: "info", adviceZH: "通常不影響行車安全，多為油箱蓋密封老化。" },
  P0500: { code: "P0500", titleZH: "車速感測器 (VSS) 異常", severity: "caution", adviceZH: "可能影響時速表、定速與變速箱換檔邏輯。" },
  P0505: { code: "P0505", titleZH: "怠速控制系統異常", severity: "caution", adviceZH: "停等紅燈時轉速可能抖動或忽高忽低，建議清潔節氣門。" },
  P0562: { code: "P0562", titleZH: "系統電壓過低", severity: "caution", adviceZH: "電瓶老化或發電機充電異常，請留意熄火後是否無法再發動。" },
  P0563: { code: "P0563", titleZH: "系統電壓過高", severity: "critical", adviceZH: "發電機穩壓器異常可能損壞車載電子設備，建議儘快檢測。" },
  P0600: { code: "P0600", titleZH: "ECU 序列通訊異常", severity: "caution", adviceZH: "確認電瓶健康度與主線組接地是否良好。" },
  P0700: { code: "P0700", titleZH: "變速箱控制系統異常請求", severity: "critical", adviceZH: "伴隨換檔頓挫或鎖檔，建議減速前往保養廠讀取變速箱專屬碼。" },
  P0715: { code: "P0715", titleZH: "變速箱輸入轉速感測器異常", severity: "caution", adviceZH: "變速箱可能進入保護模式，請小心駕駛。" },
  P0730: { code: "P0730", titleZH: "變速箱齒比不正確", severity: "critical", adviceZH: "檢查變速箱油量與油質，避免重負載行駛。" },
  P0741: { code: "P0741", titleZH: "扭力轉換器鎖定離合器性能異常", severity: "caution", adviceZH: "高速巡航轉速可能偏高，建議檢查變速箱油。" },
  P0841: { code: "P0841", titleZH: "變速箱油壓感測器異常", severity: "caution", adviceZH: "CVT 車款常見代碼，建議儘快檢查變速箱油壓與油質。" },
  P2002: { code: "P2002", titleZH: "柴油碳微粒濾清器 (DPF) 效率低", severity: "caution", adviceZH: "柴油車款需適時拉高速再生或清潔 DPF。" },
  P2096: { code: "P2096", titleZH: "觸媒後混合比過稀", severity: "info", adviceZH: "檢查排氣管接縫墊片是否漏氣或後含氧感測器。" },
  P2135: { code: "P2135", titleZH: "雙節氣門感測器電壓不一致", severity: "critical", adviceZH: "可能觸發限速保護模式，請靠邊重啟或拖吊檢修。" },
  C0035: { code: "C0035", titleZH: "左前輪速感測器異常", severity: "caution", adviceZH: "ABS/循跡防滑可能暫停運作，雨天請保持安全車距。" },
  U0100: { code: "U0100", titleZH: "與引擎電腦 (ECM) 失去通訊", severity: "critical", adviceZH: "先檢查電瓶電壓與保險絲，可能為 CAN Bus 接頭鬆脫。" },
  U0101: { code: "U0101", titleZH: "與變速箱電腦 (TCM) 失去通訊", severity: "critical", adviceZH: "檢查電瓶電壓與通訊線路，切勿強行高速行駛。" },
  U0121: { code: "U0121", titleZH: "與 ABS 防鎖死煞車模組失去通訊", severity: "caution", adviceZH: "ABS 燈會亮起，基礎煞車仍可用但失去防鎖死輔助。" },
  U0140: { code: "U0140", titleZH: "與車身控制模組 (BCM) 失去通訊", severity: "caution", adviceZH: "檢查電瓶電壓與車內保險絲盒。" },
};

export function lookupDTC(code) {
  const key = String(code || "").toUpperCase().trim();
  if (Object.prototype.hasOwnProperty.call(DTC_ENTRIES, key)) {
    return DTC_ENTRIES[key];
  }
  let prefixAdvice;
  switch (key[0]) {
    case "P":
      prefixAdvice = "動力系統（引擎或變速箱）相關故障碼，建議儘快至保養廠使用診斷儀讀取即時數據。";
      break;
    case "C":
      prefixAdvice = "底盤系統（ABS、ESP 或轉向感測器）相關異常，請放慢車速小心駕駛。";
      break;
    case "B":
      prefixAdvice = "車身系統（氣囊、空調或門鎖控制）相關異常。";
      break;
    case "U":
      prefixAdvice = "車載 CAN Bus 網路通訊異常，常見於電瓶電壓過低或接頭接觸不良。";
      break;
    default:
      prefixAdvice = "未知系統故障碼，建議至保養廠進一步檢查。";
  }
  return {
    code: key || "UNKNOWN",
    titleZH: `未收錄故障碼 (${key || "未知"})`,
    severity: "caution",
    adviceZH: prefixAdvice,
  };
}
