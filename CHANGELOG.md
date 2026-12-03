# 更新日誌

## [0.4.2] - 2026-12-03

### 新增

- **啟動器自動檢查更新與一鍵下載 (`sys_updater.ps1`)**：啟動時自動向 GitHub Releases 檢查最新版本（具備 24 小時檢查冷卻快取與連線逾時保護，避免離線或頻繁開啟時卡頓），發現新版本時可透過游標確認介面直接下載新版 `.bat` 封裝檔並引導切換。
- **無閃爍游標選單與雙區多選分頁引擎 (`ui_cursor_menu.psm1` / `ui_multiselect_menu.psm1`)**：將原單一 `ui_menu.psm1` 拆分為三大專責模組（`ui_core.psm1`、`ui_cursor_menu.psm1`、`ui_multiselect_menu.psm1`），改用 `[Console]::SetCursorPosition` 局部重繪機制徹底消除畫面閃爍，並支援方向鍵移動、`Space`／`Enter` 勾選、`Tab` 切換底部動作列、數字／快捷鍵直達與 `Confirm-CursorYesNo` 互動確認元件。
- **工具管理中心線上版本快取機制 (`data\version_cache.json`)**：開啟工具管理中心時優先讀取本地狀態與 30 分鐘有效快取實現「秒開列表」，並提供 `[C]` 鍵手動向官方來源查詢所有工具最新版本。

### 調整

- **Android Command-line Tools 官方 XML 精準解析 (`app_android.ps1`)**：從 Google 官方 `repository2-1.xml` 解析 `<remotePackage path="cmdline-tools;latest">` 區塊取得完整語意化版號與修訂版（例如 `19.0 (13114758)`），自動展開至合規的 `cmdline-tools\latest\` 目錄結構並預裝最新 `platform-tools`（ADB / Fastboot）。
- **Antigravity CLI 獨立安裝器 (`app_agy.ps1`)**：為 Antigravity CLI 補齊獨立安裝與版本查詢模組，依據處理器架構（`windows_amd64` / `windows_arm64`）從官方更新清單取得最新執行檔並自動解除檔案封鎖（`Unblock-File`）。 
- **主選單與工具管理中心操作體驗精簡**：主選單移除開發者打包快捷鍵以專注於環境啟動（`[1]`~`[4]`）與管理（`[U]`）；工具管理中心新增 `[X]` 清理下載快取與舊版殘留資料夾（自動保留 `7zr.exe`）、`[T]` 切換啟用／停用與 `[Delete]` 移除工具熱鍵。

### 修復

- **模組相依與環境還原穩定性 (`sys_core.psm1`)**：在模組載入時建立宿主機原始環境變數快照（`Restore-BaseEnvironment`），確保在不同開發模式之間切換掛載時不會殘留前一次的工具路徑或變數污染。

## [0.4.1] - 2026-12-01

### 調整

- **專案原始碼目錄扁平化重構 (`_src/`)**：將原有的 `_modules/`、`_modules/installers/` 與 `_dev/` 整併至單一層級的 `_src/` 目錄，並依職責導入統一命名規範：
  - `sys_*`：底層核心函式庫與靜態設定（`sys_core.psm1`、`sys_tools.psd1`）。
  - `ui_*`：終端機介面元件與視圖流程（`ui_menu.psm1`、`ui_launcher.ps1`、`ui_updater.ps1`）。
  - `app_*`：各工具獨立安裝與版本查詢器（`app_git.ps1`、`app_uv.ps1` 等）。
  - `dev_*`：專案打包與快照匯出工具（`dev_build.ps1`、`dev_code_dump.ps1`）。
- **受管 Python 環境隔離強化 (`app_uv.ps1`)**：設定 `UV_PYTHON_PREFERENCE=only-managed` 強制忽略宿主機系統 Python，並為 `uv python install --default` 加入參數相容降級保護與結束代碼驗證。

### 修復

- **Portable Git 下載 404 錯誤 (`app_git.ps1`)**：捨棄舊版硬編碼檔名拼湊規則，改為從 GitHub Releases `expanded_assets` 頁面動態解析符合系統架構（`64-bit` / `arm64`）的 `.7z.exe` 真實下載連結。
- **單檔封裝模式平行查詢模組名稱不符 (`ui_updater.ps1` / `dev_build.ps1`)**：將單檔執行模式下 Runspace 與記憶體模組的名稱統一對齊為 `ui_menu` 與 `sys_core`，修正封裝後的 `.bat` 在工具管理中心查詢版本時找不到模組的錯誤。
- **PowerShell 5.1 編碼解析錯位防護**：統一原始碼檔案編碼（UTF-8 with BOM），避免繁體中文 Windows 環境下 PowerShell 5.1 以 Big5 預設編碼讀取時發生雙引號吃字與語法剖析錯誤。

## [0.4.0] - 2026-11-30

### 新增

- **聲明式按需裝配架構 (`Opt-in & State-Driven`)**：徹底取消啟動環境時的自動下載機制，改以 `data\state.json` 持久化記錄各工具的啟用偏好；唯有「已安裝且已啟用」的工具才會動態注入 `PATH` 與環境變數。
- **新增多款 AI Agent 支援**：新增 **OpenAI Codex CLI**（`codex.ps1`）與 **OpenCode**（`opencode.ps1`）原生獨立執行檔安裝器，並與現有的 **Antigravity CLI (`agy`)** 共同納入可選安裝與獨立啟用體系。
- **AI Agent 共用金鑰隔離注入 (`data\agent.env`)**：啟動環境並掛載任一 AI Agent 時，自動讀取沙盒內的 `data\agent.env`（同步提供 `data\agent.env.example` 範本）注入 `OPENAI_API_KEY`、`ANTHROPIC_API_KEY`、`GEMINI_API_KEY` 等環境變數，不污染宿主機。
- **高容量互動分頁引擎 (`Invoke-PagedMenu`)**：在 `ui.psm1` 實作全鍵盤緩衝區接管（`[Console]::ReadKey($true)`），支援方向鍵／`PageUp`／`PageDown` 循環翻頁、跨頁保留輸入字串與兩段式 `Esc` 清除／返回。
- **工具管理中心完整 CRUD 與相依性檢查**：原 `[U] 工具更新中心` 升級為「工具管理中心」，新增類別篩選（`[F]`）、單筆／多筆啟用停用切換（`[T]`）、徹底移除（`[D]`）、初次建置基礎套件（`[I]`）以及 `DependsOn` 相依性防呆警告。

### 調整

- **工具設定中繼資料擴充 (`tools.psd1`)**：為所有工具新增 `Category`（分類）、`RequiredFor`（適用模式）與 `DependsOn`（依賴項）欄位，並將終端機視窗寬度調整為 `100` 欄以完整容納多欄位狀態表格。
- **主選單動態環境摘要 (`launcher.ps1`)**：主選單頂部即時顯示目前已啟用的工具總數與啟用中的 AI Agent 清單，不再於選單文字寫死固定工具組合。
- **批次更新 `[A]` 行為優化**：按下 `[A]` 僅針對「已安裝且有新版本」的工具執行更新，避免誤裝未使用的可選 AI Agent。

### 修復

- **未安裝 JDK 時啟動 VS Code 路徑例外**：修正 `Sync-VSCodeSettings` 在 `$env:JAVA_HOME` 為空值時呼叫 `[System.IO.Path]::GetFullPath()` 導致拋出「不合法的路徑格式」錯誤的問題。

## [0.3.0] - 2026-11-23

### 新增

- **無版號 python 全域執行支援**：在 `uv.ps1` 安裝受管 Python 時啟用 `--default --preview-features python-install-default`，自動建立無版號 `python.exe` 與 `python3.exe` 跳板執行檔，進入環境後可直接執行 python 指令。
- **ADB 金鑰可攜式目錄聯接**：啟動 `[4] Android 除錯` 時自動將宿主機 `%USERPROFILE%\.android` 透過 `mklink /J` 映射至沙盒 `data\.android`，包括非 NTFS 隨身碟實體檔案同步容錯，確保裝置授權憑證隨身攜帶。
- **沙盒預設系統目錄初始化**：在 `core.psm1` 的 `Initialize-PortableDirs` 新增 `data\Desktop`、`data\Downloads` 與 `data\.local\bin` 目錄建立。

### 調整

- **遷移至新版 Android CLI**：將 `android.ps1` 與 `tools.psd1` 從已棄用的 `sdkmanager.bat` 全面切換為新版 `android CLI` 執行檔，並將工具名稱與安裝目錄統一調整為 Android CLI（apps\Android）。
- **統一 uv 執行檔與驗證路徑**：將 `tools.psd1` 與 `core.psm1` 中的 uv 執行檔路徑從 `data\.uv\bin` 統一對齊至 `data\.local\bin`，並將自我檢測指令更新為 `python --version`。

### 修復

- **Android CLI 執行檔偵測與錯誤攔截**：改用遞迴檔案搜尋動態定位新版 `android.exe` 或 `android.bat`，並暫時放寬 `$ErrorActionPreference` 避免非致命 `stderr` 輸出中斷安裝；同時移除 `sdkmanager` 衝突參數並補齊 `$LASTEXITCODE` 檢查。
- **VS Code 開啟檔案對話框路徑錯誤**：預先建立沙盒 `data\Desktop` 資料夾，解決更改 `USERPROFILE` 後 Windows 原生檔案對話框找不到桌面節點而跳出「位置無法使用」警告的問題。
- **PowerShell >nul 重新導向裝置錯誤**：將 `launcher.ps1` 中 `cmd /c` 的輸出丟棄改用原生管線 `| Out-Null`，修正觸發 `FileStream` 非檔案裝置例外的問題。

## [0.2.1] - 2026-11-21

### 新增

- **輕量化 Python 環境管理 (`uv`)**：以高性能的 `uv`（`uv.ps1`）全面取代體積龐大的 WinPython，自動將受管 Python 與套件快取隔離於 `data\.uv` 沙盒中。
- **統一介面模組 (`ui.psm1`)**：建立獨立介面元件庫，統一全系統狀態標籤（`Write-Status`）、分隔線、頁首頁尾與互動式暫停提示。
- **單一設定來源 (`tools.psd1`)**：新增 `AppName` 與 `AppVer` 全域設定，讓視窗標題、打包檔名與原始碼匯出檔名自動同步，免除手動維護。
- **GitHub 無限流版本查詢 (`Get-GitHubLatestTag`)**：改用 `releases/latest` HTTP 重導向標頭解析 `git` 與 `uv` 最新版本，徹底繞過 GitHub API 每小時 60 次未認證限流。
- **Android SDK 自動裝配**：安裝 `android` 工具時，自動確保 JDK 17 就緒、自動簽署所有授權條款並預裝 `platform-tools`（ADB 與 Fastboot）。

### 調整

- **主選單架構精簡**：將 `[U]` 更名為「工具更新中心」，並將開發者專用功能 `[B] 單檔封裝打包` 與 `[O] 匯出專案原始碼快照` 移至主選單（僅在原始碼模式下顯示，單檔執行模式自動隱藏）。
- **環境啟動與設定整合**：精簡 `launcher.ps1` 環境設定表（`$profileMap`），統一使用英文標題（`Title`）同步終端機掛載日誌與視窗標題列。
- **暫存與工具集中管理**：將解壓縮工具 `7zr.exe` 移至 `apps\_cache` 集中存放，執行 `[C] 清理快取` 時自動保留不誤刪。
- **快照匯出防呆 (`code_dump.ps1`)**：自動排除所有 `PortableDEV_*` 打包檔與歷史快照檔，避免重複包入原始碼輸出中。

### 修復

- **表格欄位溢位排版**：在 `ui.psm1` 新增全形字寬計算（`Get-VisualWidth`）與超長字串自動截斷（`-Truncate`），解決工具更新中心內 OpenJDK 完整版本號過長導致表格跑版的問題。
- **VS Code 首次啟動英文介面問題**：將繁體中文語系快取（`languagepacks.json`）預熱機制整合至啟動層，首次啟動或資料夾移動／更名時自動重建索引，開啟即為完整繁體中文介面。
- **模組全域載入衝突**：統一所有子腳本採用條件式全域匯入（`Import-Module ... -Global`），修正子腳本重載模組時洗掉主程式 `Write-Status` 函式參照的錯誤。
- **單檔打包（Polyglot `.bat`）相容性**：修正 `build.ps1` 正則替換規則，完整清除記憶體函式內的 `$modRoot` 與 `Import-Module` 語句，解決單檔模式下 `$PSScriptRoot` 為空字串導致更新中心查詢失敗的問題。