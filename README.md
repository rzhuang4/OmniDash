# OmniDash

專為 **iPhone 14 Pro Max** 與**台灣行車環境**打造的原生 iOS 17+ 3D AI 智慧座艙平台（無帳號、無自建後端、全裝置端運算）。

完整涵蓋 GlassDash 核心能力並進一步強化：

- **Road Vision 裝置端視覺 AI**：RF-DETR Nano FP16（Apple Neural Engine）即時辨識汽車、行人、腳踏車、公車、貨車、紅綠燈與**台灣密集機車鑽車縫切入預警（Cut-in Warning）**。
- **單目地面投影測距 + LiDAR 一鍵校準**：善用 iPhone 14 Pro Max 後置 LiDAR 快速量測架設高度與俯仰傾角，近距融合測距。
- **雙鏡頭 DMS 疲勞分心監測 + Air Gestures 隔空手勢**：`AVCaptureMultiCamSession` 同步前鏡頭執行閉眼 EAR、打哈欠 MAR、低頭/轉頭分心偵測，以及揮手切歌、捏合調音量、張掌暫停/播放（含 4 級溫控自動節流）。
- **台灣專屬測速與高架/平面判別**：內建警政署開放資料（Dataset 7320）清洗腳本 + **區間測速即時均速／剩餘距離／安全建議車速倒數** + 科技執法 + `CMAltimeter` 氣壓計輔助高架/平面判別。
- **原生 SceneKit (Metal) 3D 座艙 & 行車影片合成**：OSM 真實車道與日夜自動光影、LDW 車道偏移高亮、30 秒循環 HEVC 錄影緩衝、一鍵合成「**上方實拍＋下方 3D 畫面**」MP4 存入相簿。
- **動態島 / 鎖定畫面 Live Activity**：即時顯示時速、速限、區間測速均速與危險警告（純本地更新，**免付費開發者帳號**）。
- **夜間鏡像 HUD & OLED 黑屏省電模式**、**哨兵模式**（震動＋人形靠近存檔，可選填 Telegram Bot 推播）、**Apple Maps 導航**、**繁中語音副駕**（離線指令＋55 組繁中 OBD-II DTC 診斷庫＋選填 Gemini API Key）。
- **單機優先 + 雙機預留**：預設純 iPhone 感測器運作，未來可隨時開啟 **BLE 4.0 ELM327 OBD-II** 與 **Multipeer / WebSocket (:8765)** 連接舊平板當大螢幕副機。

## 目錄結構

- `project.yml`：XcodeGen 雙 Target 專案規格（僅 2 個 App ID、空白 Entitlements，完全相容免費 Apple ID + SideStore / AltStore）
- `Packages/OmniDashCore/`：純 `Foundation` 核心演算法套件與 XCTest 單元測試
- `Apps/Shared/`：主 App 與 Widget Extension 共用的 `OmniDashLiveAttributes`
- `Apps/OmniDashApp/`：原生 iOS 17+ 主程式
- `Apps/OmniDashWidgets/`：動態島與鎖定畫面 Live Activity 延伸功能
- `scripts/`：RF-DETR Core ML 匯出、台灣測速資料清洗、無簽名 `.ipa` 打包與靜態驗證腳本
- `.github/workflows/build-ios-ipa.yml`：Windows / Linux 免 Mac 雲端編譯流水線

## 方案 A｜免安裝 Safari 網頁版（PWA Lite）

想立刻在 **iPhone 14 Pro Max 內建 Safari** 零安裝、免電腦、免側載上車體驗？直接開啟：

- **線上網址**：https://rzhuang4.github.io/OmniDash/
- **加入主畫面**：用 Safari 開啟後點 **分享 → 加入主畫面**，即可全螢幕離線使用（含 Service Worker 隧道快取）。
- **已支援功能**：3D 車道座艙、台灣固定／科技執法與**區間測速即時均速／建議安全車速**、3 條台灣實境 Demo 路線與模擬車速滑桿、純黑 OLED 夜間鏡像 HUD、0–60 / 0–100 km/h 彈射計時、2D G 值摩擦圓、Trip A/B 雙里程與保養倒數、繁中語音副駕與 **55 組台灣 OBD-II 故障碼百科**。

## 免 Mac 安裝原生 iOS 版到 iPhone 14 Pro Max

請見完整中文教學：[docs/SIDELOAD_GUIDE.md](docs/SIDELOAD_GUIDE.md)。

## 免責聲明

Road Vision、車道偏移警示（LDW）、疲勞偵測（DMS）與測速提醒皆屬**駕駛輔助工具**，非自動駕駛或安全認證系統；在夜間、雨天或逆光下可能漏判或延遲，絕不會替您控制煞車或方向盤。行車時請專注路況並遵守交通法規。
