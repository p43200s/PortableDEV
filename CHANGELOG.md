# 更新日誌

## [0.6.2] - 2026-12-17

### 新增

- **Rust 開發環境 (`app_rust.ps1` / `sys_config.psd1`)**：工具管理中心新增 `Rust (rustup)`（Runtime 分類），掛載於 VS Code、CMD、PowerShell 與 Claude Code 環境。
    - 下載官方 `rustup-init.exe`（SHA-256 校驗）安裝穩定版工具鏈，含 `rustfmt` 與 `clippy`；以 `--no-modify-path` 安裝，不寫入使用者 PATH 與「新增/移除程式」登錄項目。
    - `RUSTUP_HOME` / `CARGO_HOME` 指向 `apps\Rust\rustup` 與 `apps\Rust\cargo`，PATH 加入 `cargo\bin`；移除工具時一併清除。
    - 安裝時選擇 **GNU**（自帶 MinGW 連結器，免安裝，建議）或 **MSVC**（需主機的 Visual Studio Build Tools，會以 `vswhere` 偵測並提示）。ARM64 僅提供 MSVC。
    - 已安裝時以 `rustup` 就地更新與切換工具鏈，保留 crates 快取與 `cargo install` 的工具。線上版本取自 `rust-lang/rust` 最新正式版，本地版本取自 `rustc --version`。
    - 已安裝 VS Code 時自動加裝 `rust-lang.rust-analyzer` 擴充套件。
    - 環境報告新增「Cargo 目錄」；沙盒洩漏檢測 (`dev_sandbox_audit.ps1`) 加入 `rustup show home` / `cargo --version`。

## [0.6.1] - 2026-12-17

### 新增

- **Git / GitHub 帳號管理 (`svc_git.ps1` / `ui_launcher.ps1`)**：主選單新增 `[G] Git / GitHub 帳號`。
    - 顯示實際生效的 credential helper、token 儲存位置、已登入的 GitHub 帳號與預設提交者身分。
    - **登入／登出**：透過 Git Credential Manager 登入（瀏覽器、裝置碼或 Personal Access Token），可重複執行加入多個帳號；登出時從清單選擇帳號。
    - **repo 綁定帳號**：列出 `workspace` 內的 repo（或輸入其他路徑），設定 `credential.username` 固定使用的帳號，並可一併設定該 repo 的 `user.name` / `user.email`。
    - **預設提交者身分**：設定沙盒全域 `data\.gitconfig` 的 `user.name` / `user.email`。

### 修復

- **GitHub token 可能寫入主機 Windows 認證管理員 (`svc_git.ps1`)**：Portable Git 的系統層設定為 `credential.helper = helper-selector`，第一次存取遠端時會跳出選單；若選到 wincred，token 會離開沙盒，0.6.0 設定的 `GCM_CREDENTIAL_STORE=dpapi` 也不會生效。啟動時改在 `data\.gitconfig` 先以空值清除上層 helper，再固定為 GCM（`manager`，已有自訂 helper 時不覆寫）。
    - 掛載含 Git 的環境時，環境報告新增「Git 認證」一列；實際生效的 helper 含 wincred 或 helper-selector 時顯示警告。
    - `[G]` 選單提供「修復認證設定」，強制重寫為 PortableDEV 的 GCM 包裝。
- **從沙盒開啟瀏覽器時另開空白設定檔的 Chrome / Edge**：沙盒把 `USERPROFILE`／`LOCALAPPDATA` 導向 `data`，瀏覽器依此決定使用者設定檔，因此會在 `data\AppData\Local` 另開一個未登入任何網站的瀏覽器（視窗可能在背景）。GitHub 瀏覽器登入因此卡在 `please complete authentication in your browser...`。
    - **Git Credential Manager (`svc_git.ps1`)**：`data\.gitconfig` 的 credential helper 改為包裝指令，GCM 執行時改用主機的 `USERPROFILE`／`APPDATA`／`LOCALAPPDATA`（啟動器記錄於 `PORTABLE_HOST_*`），`[G]` 登入與 `git push` 時自動跳出的登入都會使用平常的瀏覽器；`HOME` 與 `GCM_*` 儲存位置仍指向 `data`，token 只存在 `data\.gcm\store`。設定只用環境變數、不含絕對路徑，換磁碟代號或換電腦不需重寫。PortableDEV 先前寫入的設定會自動升級，使用者自訂的 helper 不會被覆寫。
    - **VS Code (`svc_runtime.ps1`)**：設定 `workbench.externalBrowser` 為 `explorer.exe`。explorer 會把開啟動作轉交主機桌面程序（主機環境）執行，外部連結與 GitHub / Microsoft 帳號登入都會使用平常的瀏覽器；使用者指定其他瀏覽器時不覆寫。
    - **支援 `BROWSER` 環境變數的 CLI（OpenCode、Python `webbrowser`、gh 等）(`sys_core.psm1`)**：沙盒內設定 `BROWSER` 為 `explorer.exe`。
- **沙盒內沒有 Git 提交者身分**：`HOME` 導向 `data` 後讀不到主機的 `~\.gitconfig`，commit 會出現 `Author identity unknown`。可在 `[G]` 設定預設身分，或為個別 repo 設定。

### 已知限制

- **Claude Code 登入仍會開啟沙盒設定檔的瀏覽器**：Claude Code 直接呼叫系統開啟網址，沒有可設定瀏覽器的選項。登入時若跳出空白的 Chrome，可將 Claude Code 畫面上顯示的登入網址複製到平常的瀏覽器開啟（授權回呼走 localhost，同一台電腦的任何瀏覽器都可完成）。登入只需一次，憑證存於 `data\.claude`。

## [0.6.0] - 2026-12-17

### 新增

- **Claude Code 獨立選單 (`svc_claude.ps1` / `ui_launcher.ps1`)**：
    - 主選單新增 `[5] Claude Code`：在 `workspace` 資料夾啟動 Claude Code 或 Remote Control（`claude rc`），並顯示 Claude、本機模型、Llama 與協作 Skill 狀態。
    - **收錄 Claude_RC**：單一執行檔支援命令列參數 `--claude`／`--claude-rc`，略過更新檢查與主選單直接啟動，結束時自動回收 llama-server；不再需要另外的 `Claude_RC.bat`。
    - **開機自動啟動**：可開關，在主機「啟動」資料夾建立／移除以最小化視窗開啟的捷徑（這是 PortableDEV 唯一刻意寫入主機的位置，開啟前會先說明）。
    - **建立獨立啟動捷徑**：在根目錄建立「Claude Code」與「Claude Code RC」捷徑，可選擇是否也放到主機桌面。
    - **捷徑自我修復**：因單檔檔名帶版本號，啟動新版時會把指向同一根目錄舊版 `PortableDEV_*.bat` 的捷徑自動改指向目前版本。
    - **啟動時一併啟動 Llama** 開關（設定存於 `data\launcher.json`）。
- **Claude × 本機模型協作：local-coder Skill**：
    - 啟動 Claude Code 時自動安裝 `data\.claude\skills\local-coder`（`SKILL.md` 與 `delegate.ps1`）。Claude 負責規劃、審查與除錯，把規格明確的寫碼工作透過 `opencode run` 委派給 llama.cpp 上的本機模型，完成後印出 `git status` 與 `git diff --stat` 供 Claude 審查。
    - Skill 更新時只覆蓋使用者未修改過的檔案（以雜湊比對）；選單提供「重新安裝」強制覆寫。
- **內建模型新增 Qwen4-35B-A3B (Q4_K_M)**（bartowski，約 34.7GB）。既有使用者的 `models.json` 會自動補入；若先前已用自訂網址加入同一檔案，保留原本的 Id 與啟用狀態，只更新名稱與說明。
- **終端機介面支援滑鼠 (`ui_toolkit.psm1`)**：單擊移動焦點、再點一次或雙擊執行、多選清單點擊即勾選、滾輪上下移動（到頁首／頁尾自動翻頁）、點頁碼列左右半邊翻頁、右鍵返回；「是／否」對話框可直接點選。只在等待輸入時開啟滑鼠模式並暫停 QuickEdit，之後立即還原，不影響子程式的文字選取。
- **沙盒洩漏檢測腳本 (`dev_sandbox_audit.ps1`，開發用)**：對主機使用者目錄拍快照，掛載完整環境並執行各工具常用指令後，列出主機上新增或變動的項目。

### 調整

- **硬體參數檔位改為獨立頁面並可綁定給各模型 (`ui_ai_manager.ps1` / `sys_core.psm1`)**：
    - `[P]` 由循環切換改為表格選擇頁，列出各檔位的 `-ngl`、上下文、輸出上限與 KV 快取；`●` 標示生效中，`★` 標示依偵測到的 VRAM（`nvidia-smi`，或登錄檔）建議的檔位。
    - `[Enter]` 綁定給目前模型、`[G]` 設為全域預設、`[X]` 解除綁定。切換模型時自動套用該模型綁定的檔位；模型清單新增「檔位」欄。
    - OpenCode 同步時，各模型的上下文／輸出上限依其綁定檔位分別宣告。
- **預設模型只植入一次**：`models.json` 新增 `SeededDefaults`。新版加入的預設模型只會補入一次，使用者「徹底刪除」後不會再出現。

### 修復

- **從選單啟動 Claude Code 出現 `Input must be provided ... when using --print` (`svc_claude.ps1`)**：選單會收集 Action 的輸出，使 `claude` 的 stdout 被導向管線，Claude Code 判定為非互動而改走 `--print` 模式。改以 `Start-Process -NoNewWindow` 啟動，直接繼承主控台（與 CMD／PowerShell 選項相同）。捷徑的 `--claude`／`--claude-rc` 直接模式原本就不受影響。
- **滑鼠開關 (`ui_toolkit.psm1`)**：開啟滑鼠時會暫停 QuickEdit，因此無法用滑鼠選取複製畫面文字。任何選單按 `[F8]` 即可切換滑鼠模式，說明列會顯示目前狀態；設定存於 `data\launcher.json` 的 `MouseEnabled`（預設開）。
- **沙盒封閉性補強 (`sys_core.psm1` / `sys_config.psd1` / `ui_launcher.ps1`)**：
    - `TEMP`／`TMP` 導向 `data\Temp`（每次啟動清除超過 7 天的項目），npm、uv、Claude Code 與 Add-Type 的暫存檔不再留在主機。
    - 主程式本身在啟動時即進入沙盒，llama-server 等背景程序也不再使用主機環境。
    - 新增 `HOMEDRIVE`／`HOMEPATH`、`XDG_CONFIG_HOME`／`XDG_CACHE_HOME`／`XDG_DATA_HOME`／`XDG_STATE_HOME` 與 `CUDA_CACHE_PATH`（NVIDIA 核心快取原本會寫入主機 `%APPDATA%\NVIDIA\ComputeCache`）。
    - **Git Credential Manager** 改用 DPAPI 加密檔存於 `data\.gcm\store`，不再寫入 Windows 認證管理員。**注意**：DPAPI 檔案綁定電腦與 Windows 帳號，換電腦後需要重新登入一次 Git 遠端。
    - 更新檢查不再於 `data` 不存在時寫入主機 `%TEMP%`。
- **選單結束後的輸出覆蓋說明列 (`ui_toolkit.psm1`)**：局部重繪後游標停在說明列尾端，選單結束或執行動作時的訊息（如安裝 llama.cpp 時的「正在取得發行檔清單」）會接在說明列後面並覆蓋操作提示列。局部重繪後游標改停回選單下方的空白行，離開選單時再空一行。
- **長文字截斷與折行錯亂 (`ui_toolkit.psm1`)**：選單說明列與操作提示列過長時不再以「...」截斷，改為自動折行（說明列依最長的說明固定行數，移動焦點時版面不跳動）；「是／否」對話框的提示文字過長時，選項改到下一行，避免重繪時留下折行殘影。操作提示改為 `[F8] 開／關滑鼠`。
- **conhost 局部重繪錯位 (`ui_toolkit.psm1`)**：傳統主控台的清除畫面會捲動可視區，局部重繪的游標定位改為扣除 `WindowTop`，修正方向鍵移動後焦點列與說明列畫到錯誤位置的問題（Windows Terminal 不受影響）。

### 已知限制

- **Android `.android` 目錄聯接**：adb 在 Windows 上固定以系統 API 取得主機家目錄，無法用環境變數導向沙盒，所以維持原本的做法：在主機建立指向沙盒的目錄聯接，或同步金鑰。
- **Qwen4-35B-A3B 不支援 `--cache-reuse`**：實測 llama-server 會停用此功能，而且連共同前綴都不會重用（混合式注意力架構）。OpenCode 每次呼叫都會重新處理完整 prompt（約 3.5～4.7 萬 token，RTX 3090 Ti 約 10～15 秒），因此未加入此參數。

## [0.5.2] - 2026-12-06

### 修復

- **llama.cpp 掛載至終端機 PATH (`ui_launcher.ps1` / `sys_config.psd1`)**：
    - 將 `llamacpp` 加入 VS Code、CMD 與 PowerShell 三種環境的掛載清單，可直接以 `llama-server` 等指令呼叫，並納入環境自我檢測。
- **沙盒封閉性補強 (`sys_config.psd1` / `sys_core.psm1`)**：
    - **OpenJDK 17 / 25**：Java 的 `user.home` 由 Windows API 取得、不受 `USERPROFILE` 影響，改以 `JDK_JAVA_OPTIONS=-Duser.home` 導向 `data\`，並新增 `GRADLE_USER_HOME=data\.gradle`，避免 Gradle / Maven / jshell 寫入主機使用者目錄；環境檢測自動略過 JVM 的 `Picked up ...` 提示行。
    - **OpenAI Codex CLI**：新增 `CODEX_HOME=data\.codex`（Rust 版本同樣以 Windows API 取得家目錄）。
    - **PowerShell 模組路徑**：`PSModulePath` 的使用者模組目錄改指向 `data\Documents\WindowsPowerShell\Modules`，移除主機「文件」資料夾路徑。

## [0.5.1] - 2026-12-05

### 調整

- **硬體 VRAM 參數檔位級距調整 (`sys_config.psd1` / `ui_ai_manager.ps1`)**：
    - 將原有的 `8G`、`8~16G`、`16~24G`、`大於 24G` 四檔預設集重新規劃為更符合主流顯卡規格的 **`8G`**、**`12~16G`**、**`20~24G`** 與 **`32G 以上`**（預設檔位調整為 `12_16G`）。
    - 依各級距顯存容量優化預設上下文長度（`CtxSize`：`16K` / `32K` / `64K` / `128K`）與最大輸出上限（`OutputLimit`：`8K` / `12K` / `16K` / `32K`），並將所有檔位的 KV 快取量化格式統一為 `q8_0`，提升長上下文推論精度與穩定度。
        
- **OpenCode 模型設定精準化 (`svc_ai_runtime.ps1`)**：
    - `Sync-OpenCodeConfig` 同步模型清單至 `data\.config\opencode\opencode.json` 時，改為明確寫入 `limit.context` 與 `limit.output` 上限參數，避免 OpenCode 誤判本地模型上下文視窗或提早截斷輸出。
    - 調整預設模型綁定邏輯：若啟用中模型不存在，僅移除原本指向 `llamacpp/` 的預設設定，保留使用者手動指向其他雲端供應商的模型組態。
- **工具管理中心狀態標示統一 (`ui_tool_manager.ps1`)**：
    - 工具名稱前的狀態符號由原本的 `[啟用]` / `[停用]` 文字標籤改為 **`●`**（啟用中）與 **`○`**（已安裝未啟用／未安裝），與「本地端 AI 管理」介面視覺規範全面對齊，讓列表版面更精簡清晰。
- **環境自我檢測輸出解析優化 (`sys_core.psm1`)**：
    - 針對 `llama.cpp`（`llama-server --version`）的驗證輸出新增專屬過濾規則，優先擷取 `version :` 關鍵行，避免在環境報告中顯示冗長的建置環境資訊。

### 修復

- **交互式選單視窗寬度自適應 (`ui_toolkit.psm1`)**：
    - 移除寫死的 100 欄視窗寬度限制，新增 `Get-UiContentWidth` 動態偵測終端機視窗寬度（介於 40 至 100 欄之間），避免在較窄的終端機視窗內發生表格與分隔線自動換行跑版。
- **巢狀選單狀態隔離與分頁高度固定 (`ui_toolkit.psm1`)**：
    - 明確初始化 `$pageCount = $null` 並新增 `$btnOffset` 紀錄機制，修正巢狀呼叫選單（例如從「本地端 AI 管理」進入「工具管理中心」）或切換分類篩選時，外層變數干擾與底部按鈕游標錯位的問題。
    - 分頁模式下自動補足清單區空白列並保留頁碼列高度，確保篩選或翻頁時下方操作按鈕位置固定不跳動。

## [0.5.0] - 2026-12-05

### 新增

- **本地端 LLM 推論引擎與背景服務生命週期管理 (`app_llamacpp.ps1` / `svc_ai_runtime.ps1`)**：
  - 支援一鍵安裝 `llama.cpp`（自動解析 GitHub 最新 `bNNNN` 建置標籤），並提供 **CUDA 12**、**CUDA 13** 與 **Vulkan** 三種運算後端變體選擇（自動合併對應 `cudart` 執行庫，並在切換不同後端時強制先清除舊檔以避免 DLL 衝突）。
  - 實作背景推論服務管理（`Start-LlamaServerBackground` / `Stop-LlamaServerBackground`），具備 Port 占用偵測與自動遞增避讓（`Find-AvailableLlamaPort`）、`/health` 就緒輪詢（支援按 `Esc` 隨時取消載入）、執行期狀態追蹤（`data\llama_runtime.json`）以及 **Win32 Console 關閉攔截（`PortableDevConsoleGuard`）與 `PowerShell.Exiting` 全場景資源回收掛鉤**，確保關閉視窗時自動終止背景程序、釋放 VRAM 並解除隨身碟 `.gguf` 模型與 DLL 檔案鎖定。
  - 推論服務啟動或切換模型時，自動以 Read-Modify-Write 模式將實際綁定埠號與已下載模型同步寫入 `data\.config\opencode\opencode.json`，讓 **OpenCode** 開箱即用本地端模型。
- **本地端 AI 管理中心 (`ui_ai_manager.ps1`) 與硬體 VRAM 參數檔位 (`Models\models.json`)**：
  - 主選單新增 `[L] 啟動/停止 Llama` 一鍵切換推論服務與 `[M] 本地端 AI 管理` 專責介面，並於主選單儀表板即時顯示 Llama 連線位址、運算後端與目前啟用模型。
  - 內建 **Gemma 4 26B A4B**、**Qwen3-Coder-30B-A3B**、**DeepSeek-R1-Distill-Qwen-7B** 與 **Devstral-Small 24B** 四款精選 Q4_K_M GGUF 模型推薦清單，支援斷點續傳下載、單選互斥啟用（運行中自動平滑重啟切換）、自訂 GGUF 直連網址新增（自動轉換 Hugging Face `/blob/` 為 `/resolve/`）、名稱／說明編輯（`[E]`）與檔案／紀錄雙模式刪除（`[Del]`）。
  - 內建 **8G**、**8~16G**、**16~24G** 與 **大於 24G** 四檔硬體 VRAM 預設參數集，按 `[P]` 即可循環切換並自動調整 GPU 卸載層數（`-ngl`）、上下文長度（`-c`）、Flash Attention（`-fa`）與 KV 快取量化格式（`-ctk` / `-ctv`）。
- **新增 Anthropic Claude Code 支援 (`app_claude.ps1`)**：
  - 串接 Anthropic 官方發布端點查詢最新原生執行檔，透過官方 `manifest.json` 進行 **SHA-256 雜湊校驗**，免依賴 Node.js 即可獨立運行，並自動將設定與登入狀態隔離於 `data\.claude`（同步注入 `CLAUDE_CODE_GIT_BASH_PATH` 指向可攜版 Git Bash）。

### 調整

- **宣告式資料驅動安裝引擎 (`sys_core.psm1` / `sys_tools.psd1`)**：
  - 將原有的 `sys_downloader.psm1`、`sys_installer.psm1` 整併回 `sys_core.psm1`，並導入資料驅動的宣告式查詢與安裝調度器（`Invoke-ToolInstaller`），支援 `AdoptiumApi`、`NodeIndex`、`JsonManifest` 與 `GitHubTag` 四種來源類型及 `DirectCopy`、`SingleBinary`、`NestedDir` 安裝原語，正式淘汰 `app_jdk.ps1`、`app_nodejs.ps1`、`app_agy.ps1`、`app_codex.ps1` 與 `app_opencode.ps1` 等重複性腳本。
  - 擴充 `apps\installed.json` 登記格式，新增 `Variant` 欄位以記錄工具安裝變體（例如 `cuda12` / `cuda13` / `vulkan`）。
- **模組架構精簡整併 (`svc_runtime.ps1` / `ui_toolkit.psm1`)**：
  - 將 `svc_vscode.ps1` 與 `svc_android.ps1` 整併為統一執行期環境服務 `svc_runtime.ps1`（透過 `-Target` 與 `-Action` 路由分派）。
  - 將 `ui_core.psm1`、`ui_cursor_menu.psm1` 與 `ui_multiselect_menu.psm1` 整併為統一終端機 UI 互動與排版引擎 `ui_toolkit.psm1`（`Invoke-InteractiveMenu` 同時支援 `Single` 與 `Multi` 模式，並新增動態資料提供者 `ItemsProvider` 與自訂多欄格式化 `FormatItem`）。
- **VS Code 啟動留守守護機制 (`ui_launcher.ps1`)**：啟動 `[1] VS Code` 後，主視窗將維持留守狀態作為 `llama-server` 的唯一生命週期守護者，方便隨時按任意鍵返回主選單啟停推論服務或切換模型。

### 修復

- **受管 Python 可攜路徑相容性 (`app_uv.ps1`)**：移除 `uv` 建立的絕對路徑 `.exe` 跳板，改於 `data\.local\bin` 生成基於相對路徑（`%~dp0`）的 `python.cmd` 與 `python3.cmd` 批次轉發器，徹底解決隨身碟更換電腦或變更磁碟代號後 `python` 指令失效的問題。

## [0.4.3] - 2026-12-05

### 新增

- **通用斷點續傳下載引擎 (`sys_downloader.psm1`)**：獨立抽離下載與快取邏輯，支援動態同層 `_cache` 暫存斷點續傳，並提供快取保留（`-KeepInCache`）與直達目標目錄雙模式，同時統一 `Get-Portable7Zip` 解壓縮依賴取得。
- **通用解壓與集中化安裝登記引擎 (`sys_installer.psm1`)**：整合 `Expand-PortableArchive` 與三大標準安裝原語（`Install-SingleBinaryPackage`、`Install-NestedDirPackage`、`Install-DirectArchivePackage`），並透過 `Complete-ToolInstall` 將已安裝工具版本、目錄、架構與時間集中登記於 `apps\installed.json`（正式汰除分散於各目錄的 `version.txt`）。
- **執行期環境服務模組 (`svc_vscode.ps1` / `svc_android.ps1`)**：將 VS Code 可攜目錄初始化、JDK／Python 路徑同步、語系快取重建與背景啟動，以及 Android `.android` 目錄聯接（Junction）與金鑰備援同步從主選單與核心庫獨立抽離，支援開發腳本與單檔記憶體函式雙模式調用。

### 調整

- **系統核心瘦身與表現層分離 (`sys_core.psm1` / `ui_core.psm1`)**：將環境自我檢測重構為資料查詢（`Get-EnvironmentCheckReport`）與視圖渲染（`Show-EnvironmentReport`）分離架構，並在 `ui_core.psm1` 新增 `Write-Divider`、`Write-KeyValueList` 與 `Write-StepBanner` 共用排版元件。
- **全工具安裝器與管理中心全面對接新架構 (`app_*.ps1` / `sys_updater.ps1` / `ui_updater.ps1`)**：全部 9 支工具安裝器與啟動器更新模組全面改用新下載／安裝引擎；工具管理中心改用 `Get-InstalledManifest` 單次讀取快取查詢本地狀態，並在移除工具時同步清理 `apps\installed.json` 紀錄。
- **升級注意事項**：因本版本正式淘汰舊版 `version.txt` 改採 `apps\installed.json` 集中登記，從舊版覆蓋升級後，請前往 `[U] 工具管理中心` 重新勾選已安裝工具執行一次安裝以建立清單紀錄。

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

- **輕量化 Python 環境管理 (`uv`)**：以高性能的 `uv`（`uv.ps1`）全面取代體積龐大的 WinPython，自動將受管 Python 與套件快取隔離於 `data\.uv` 目錄中。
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