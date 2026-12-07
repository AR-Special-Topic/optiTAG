# optiTAG CX-3 實驗模式操作指南

1. 在 macOS 切換至 `test/ppfr-mvp-integrated`。依既有 README 設定 Firebase 與 CocoaPods，從 `optiTAG.xcworkspace` 打開專案。
2. 準備同一份本機 AG-4 交付。在 repository 根目錄執行 `python3 tools/ppfr/install_models.py /絕對路徑/ppfr-experiments`。工具先核對四個 FP16 .mlpackage 的全部 constituent SHA-256，再安裝到 App 的同步目錄。Xcode 應在裝置 bundle 內編譯出四個同名 .mlmodelc。這些模型受研究授權限制，保存在本機。
3. 在配備 macOS Core ML runtime 的電腦安裝 AG-4 export 環境後，執行 `bash tools/ppfr/run_native_checks.sh /絕對路徑/ppfr-experiments`。保留 AG-4 FP32／FP16 原生驗證與 Swift harness 的完整輸出。既有 App contract 檢查可另外執行 `zsh Tests/run-contract-checks.sh`。
4. 在 Xcode 選擇實際 iPhone、原有簽署設定與 App target，Build and Run。保留 Xcode 版本、iOS 版本、iPhone 型號、App commit 及建置日誌。
5. 首先在既有人物頁新增測試人物。切到設定頁的「PPFR 辨識與量測」，掃描並連線 ESP32，點「讀取 PPFR 裝置能力」。以 OV3660 或 SD Easy 選定恰有一張人臉的來源，選擇此人物並按「註冊此模式人臉」。切回「辨識模式」後送出查詢。
6. 在四種模式各自註冊與查詢。Mode 00 使用 AG-4 Validation 鎖定 FPIR 1% 參考點。其他模式預設選擇 seed 1001，可切換實驗 operating point。所有模式為 PRIVACY_UNVERIFIED。
7. 量測頁可做單次重播、重複或 28 張 Easy 重播，並匯出 CSV／JSON。將結果、Xcode／原生驗證日誌及流程中的錯誤碼連同版本資料交回本地工作區。匯出只供授權研究環境使用，辨識結果可能含人物資訊。

既有音訊事件、SD 匯出與 ONNX 流程使用產品原有入口。PPFR 頁面的手動 Camera／SD 請求各有獨立 capture event、request 和 face 識別碼。目前四模式實驗請求不會附加到既有 VAD 音訊事件。
