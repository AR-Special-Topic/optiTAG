# optiTAG CX-3 實驗模式操作指南

## 將 AG-4 模型安裝到 Xcode 專案

`.pth` 是 PyTorch checkpoint。optiTAG 的 iOS 推論使用 AG-4 已匯出的四套 FP16 Core ML `.mlpackage`，可直接安裝。

1. 從 Windows 的 `PartialSlerp/ppfr-experiments/export/coreml/fp16/` 複製以下四個完整套件到 Mac。也可從本機研究封存的 `PartialSlerp/PPFR_MVP_Results/03_models/coreml/fp16/` 取得同一份套件。將檔案放成下列結構，並保留每個套件內的 `Manifest.json` 和 `Data/`。

   ```text
   ppfr-experiments/
   └── export/coreml/fp16/
       ├── ir18_exp00.mlpackage
       ├── ir18_exp01.mlpackage
       ├── ir18_exp10.mlpackage
       └── ir18_exp11.mlpackage
   ```

2. 在 Mac 上進入 optiTAG repository 根目錄。將指令中的 `ppfr-experiments` 路徑換成 Mac 上的實際位置，使用 Python 3.11 或更新版本執行。傳給腳本的是包含 `export/` 的上層目錄。

   ```bash
   git switch test/ppfr-mvp-integrated
   python3 tools/ppfr/install_models.py "/你的路徑/ppfr-experiments"
   ```

   看到 `Verified 4 FP16 Core ML packages` 表示四套模型的檔案都通過 SHA-256 核對，且已安裝至 `optiTAG/Recognition/PPFR/LocalModels/`。模型受研究授權限制，保留在本機。

3. 依既有 README 設定 Firebase 與 CocoaPods，開啟 `optiTAG.xcworkspace`。在專案導覽列展開 `optiTAG → Recognition → PPFR → LocalModels`，確認可見四個套件。選擇 `optiTAG` scheme 並按 **⌘B**。Xcode 建置時會將這些套件編譯為 App bundle 內的同名 `.mlmodelc`。

## 原生驗證與 iPhone 操作

1. 若要執行原生驗證，請在同一個 `ppfr-experiments` 目錄中一併保留 `export/coreml/fp32/`、`handoff/ag4/validation_tools/` 與 `handoff/ag4/synthetic_golden_vectors/`。在配備 macOS Core ML runtime 的電腦安裝 AG-4 export 環境後，執行 `bash tools/ppfr/run_native_checks.sh "/你的路徑/ppfr-experiments"`。保留 AG-4 FP32／FP16 原生驗證與 Swift harness 的完整輸出。既有 App contract 檢查可另外執行 `zsh Tests/run-contract-checks.sh`。
2. 在 Xcode 選擇實際 iPhone、原有簽署設定與 App target，Build and Run。保留 Xcode 版本、iOS 版本、iPhone 型號、App commit 及建置日誌。
3. 首先在既有人物頁新增測試人物。切到設定頁的「PPFR 辨識與量測」，掃描並連線 ESP32，點「讀取 PPFR 裝置能力」。以 OV3660 或 SD Easy 選定恰有一張人臉的來源，選擇此人物並按「註冊此模式人臉」。切回「辨識模式」後送出查詢。
4. 在四種模式各自註冊與查詢。Mode 00 使用 AG-4 Validation 鎖定 FPIR 1% 參考點。其他模式預設選擇 seed 1001，可切換實驗 operating point。所有模式為 PRIVACY_UNVERIFIED。
5. 量測頁可做單次重播、重複或 28 張 Easy 重播，並匯出 CSV／JSON。將結果、Xcode／原生驗證日誌及流程中的錯誤碼連同版本資料交回本地工作區。匯出只供授權研究環境使用，辨識結果可能含人物資訊。

既有音訊事件、SD 匯出與 ONNX 流程使用產品原有入口。PPFR 頁面的手動 Camera／SD 請求各有獨立 capture event、request 和 face 識別碼。目前四模式實驗請求不會附加到既有 VAD 音訊事件。
