# Windows / Linux 免 Mac 雲端編譯與 SideStore / AltStore 安裝指南

本指南協助你在**沒有 Mac** 的情況下，透過 **GitHub Actions (`macos-15`)** 自動匯出 RF-DETR Core ML 模型、編譯無簽名 `.ipa`，並使用 **SideStore**（推薦，支援 iPhone 免電腦無線自動續簽）或 **AltStore / Sideloadly** 安裝到你的 **iPhone 14 Pro Max**。

---

## 第一步：將 OmniDash 推上你的 GitHub 倉庫

1. 在 GitHub 建立一個新的倉庫（建議命名為 `OmniDash`，**Public 倉庫享有免費不限量 macOS runner 分鐘數**；Private 倉庫每月也有免費額度）。
2. 在本機終端機（或此專案目錄）推送程式碼：

```bash
cd OmniDash
git add .
git commit -m "Initial OmniDash iOS 17+ cockpit platform"
git remote add origin https://github.com/<你的帳號>/OmniDash.git
git push -u origin main
```

---

## 第二步：觸發雲端自動編譯 `OmniDash-unsigned.ipa`

1. 打開你的 GitHub 倉庫 → 點擊上方 **Actions** 分頁。
2. 左側選擇 **Build OmniDash Unsigned iOS IPA**。
3. 推送後會自動觸發，或點擊右上角 **Run workflow** 手動執行：
   - `include_rfdetr_model`：預設勾選 `true`（首次執行會匯出 `RFDETRNano_fp16_ane.mlpackage` 約需 2–4 分鐘，完成後自動快取）。
   - `refresh_taiwan_cameras`：預設勾選 `true`（自動嘗試抓取警政署 Dataset 7320 最新固定測速點位，若當下政府網站逾時會自動退回內建精選庫）。
4. 等待綠燈完成後，在該次執行頁面最下方 **Artifacts** 下載 `OmniDash-unsigned-ipa.zip`，解壓縮即得到 **`OmniDash-unsigned.ipa`**。

---

## 第三步：在 iPhone 14 Pro Max 開啟開發者模式

1. 前往 iPhone **設定 → 隱私權與安全性 → 開發者模式** → 開啟。
2. 依提示重新開機並確認啟用。

---

## 第四步：透過 SideStore 安裝（推薦，免接電腦無線續簽）

> 本專案已刻意設計為**僅 2 個 App ID**（`com.omnidash.app` 與 `com.omnidash.app.widgets`），並採用**完全空白的 Entitlements**，保證免費 Apple ID（每週 10 個 App ID 上限）可成功簽名並啟用動態島！

1. 在 Windows / Linux 上先依 [SideStore 官方文件](https://sidestore.io/) 完成一次性的配對與安裝 SideStore 到 iPhone 14 Pro Max（只需配對這一次，搭配 WireGuard VPN 即可每 7 天在手機上直接續簽）。
2. 將下載的 **`OmniDash-unsigned.ipa`** 傳到 iPhone 的「檔案」App。
3. 打開 **SideStore → My Apps → 左上角 `+`** → 選取 `OmniDash-unsigned.ipa`。
4. 登入你的免費 Apple ID 完成自動重簽（若詢問是否保留 Extension，**請保留 `OmniDashWidgets`** 以啟用動態島即時儀表）。
5. 替代方案：也可使用 Windows 的 **Sideloadly** 或 **AltServer (AltStore)** 透過 USB 線直接拖入 `.ipa` 簽名安裝。

---

## 第五步：上車前快速測試與校準（Demo Drive 免開車實測）

1. 首次開啟 OmniDash，依序允許 **相機、麥克風、語音辨識、定位（永遠或使用期間）、動作與健身（氣壓計）、相簿新增** 權限。
2. 點擊右下角 **設定**：
   - 先點擊 **「啟動 Demo Drive（辛亥隧道區間測速示範）」**，不用出門即可測試 3D 車道與台灣機車警示、動態島即時時速與區間均速倒數、語音播報、夜間鏡像 HUD！
3. 架上擋風玻璃支架後（建議橫向放置、鏡頭無遮蔽且避開冷氣出風口過度凝結或太陽直射）：
   - 在設定頁點擊 **「一鍵 LiDAR 自動校準」**（約 3 秒完成架設高度與俯仰角量測）。
   - 微調「**引擎蓋基準線 Y**」滑桿，使橘色虛線對齊畫面中引擎蓋上緣。
4. 夏天大太陽下若發現手機提示微溫或高溫節流，點擊下方 **「黑屏省電」**，螢幕關閉省電降溫的同時，Road Vision、測速提醒、行車錄影與動態島依然在背景正常運作。
