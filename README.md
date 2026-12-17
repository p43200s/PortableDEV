# PortableDEV — 可攜式開發環境啟動器

專為 Windows 設計的輕量、免安裝、沙盒隔離式開發環境整合工具。無需系統管理員權限，不會寫入系統環境變數或登錄檔；只需將資料夾放在隨身碟或雲端硬碟，就能在任意 Windows 電腦上使用。

## 🧰 整合工具清單

所有工具皆直接從官方 API 或 GitHub Releases 取得最新版本，可於 `工具管理中心` 安裝、更新、切換啟用／停用與移除。

| 分類 | 名稱 | 官方來源 | 說明與整合應用 |
| :--- | :--- | :--- | :--- |
| **Core** | **Portable Git** | [Git for Windows](https://gitforwindows.org/) | Git 版本控制工具。 |
| **Runtime** | **OpenJDK 17** | [Eclipse Adoptium](https://adoptium.net/) | Java 開發套件；為 **Android CLI** 提供環境掛載。 |
| **Runtime** | **OpenJDK 25** | [Eclipse Adoptium](https://adoptium.net/) | Java 開發套件。 |
| **Runtime** | **Rust** | [rustup](https://rustup.rs/) | Rust 穩定版工具鏈（cargo、rustc、rustfmt、clippy）；預設 GNU 工具鏈自帶連結器，免安裝 Visual Studio。 |
| **Runtime** | **Node.js LTS** | [Node.js](https://nodejs.org/) | JavaScript 執行環境；支援各類前端工具運作。 |
| **Runtime** | **uv** | [astral-sh/uv](https://github.com/astral-sh/uv) | Python 版本與套件管理器。 |
| **Runtime** | **llama.cpp** | [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp) | 本地端 LLM 推論引擎。 |
| **Editor** | **Android CLI** | [Android Developers](https://developer.android.com/) | Android 官方命令列工具組；自動預裝 `platform-tools`。 |
| **Editor** | **VS Code** | [Visual Studio Code](https://code.visualstudio.com/) | 程式碼編輯器；預裝繁體中文語系與 Python 擴充套件。 |
| **Agent** | **Antigravity CLI** | [Antigravity](https://antigravity.google/) | Google AI 程式碼助手。 |
| **Agent** | **OpenAI Codex CLI** | [openai/codex](https://github.com/openai/codex) | OpenAI AI 程式設計代理。 |
| **Agent** | **Claude Code** | [Anthropic](https://docs.anthropic.com/) | Anthropic AI 程式開發代理。 |
| **Agent** | **OpenCode** | [anomalyco/opencode](https://github.com/anomalyco/opencode) | 開源 AI 程式設計代理；自動與本地端 `llama.cpp` 推論服務同步組態。 |

### 🧠 本地端 AI 模型管理

- **GPU 運算後端**：安裝 `llama.cpp` 時可依顯示卡選擇 **CUDA 12**、**CUDA 13** 或通用 **Vulkan** 後端。
- **GGUF 模型庫**：內建 **Gemma 4 26B A4B**、**Qwen3-Coder-30B-A3B**、**DeepSeek-R1-Distill-Qwen-7B**、**Devstral-Small 24B** 與 **Qwen4-35B-A3B** 清單，支援輸入 `.gguf` 網址（轉換 Hugging Face `/blob/` 連結）並儲存於管理清單中。
- **硬體參數檔位**：提供 **8G**、**12~16G**、**20~24G** 與 **32G 以上** 四個檔位，在獨立頁面中選擇；可綁定給個別模型（切換模型時自動套用），並依偵測到的 VRAM 標示建議檔位。

### 🦀 Rust 開發環境

- **安裝位置**：rustup 與工具鏈放在 `apps\Rust\rustup`（`RUSTUP_HOME`），cargo 與 crates 快取放在 `apps\Rust\cargo`（`CARGO_HOME`）。不會修改主機的 PATH 或登錄檔，移除工具時一併清除。
- **兩種工具鏈**：安裝時選擇。
    - **GNU（建議）**：`x86_64-pc-windows-gnu` 自帶 MinGW 連結器，免安裝、免系統管理員權限，隨身碟可直接使用。純 Rust 專案可直接編譯；需要編譯 C/C++ 原始碼的 crate（`cc`、`bindgen` 等）須另備 gcc / clang。
    - **MSVC**：Windows 官方 ABI，需主機另外安裝 Visual Studio Build Tools（C++ 建置工具）。安裝時會自動偵測並提示。
- **就地更新**：更新時以 `rustup` 更新工具鏈，保留 crates 快取與 `cargo install` 安裝的工具；也可藉此切換 GNU / MSVC。
- **VS Code**：已安裝 VS Code 時自動加裝 `rust-analyzer` 擴充套件。

### 🤝 Claude Code × 本機模型協作

主選單 `[5] Claude Code` 提供：

- 在 `workspace` 資料夾啟動 **Claude Code** 或 **Remote Control**（`claude rc`）。
- **開機自動啟動 Remote Control**，以及在根目錄（可選主機桌面）**建立獨立啟動捷徑**。捷徑會呼叫 `PortableDEV_x.y.z.bat --claude` 或 `--claude-rc`，升級後啟動新版一次就會自動改指向新版。
- **local-coder Skill**：啟動時自動安裝到 `data\.claude\skills`。Claude 負責規劃、審查與除錯，把規格明確的寫碼工作透過 OpenCode 委派給 llama.cpp 上的本機模型（建議 Qwen4-35B-A3B），完成後再由 Claude 用 `git diff` 審查並執行測試。

### 🔑 Git / GitHub 帳號

主選單 `[G] Git / GitHub 帳號` 提供：

- **token 只存在沙盒**：Git Credential Manager 以 DPAPI 加密檔存於 `data\.gcm\store`。啟動時會在 `data\.gitconfig` 固定 `credential.helper = manager`，取代 Portable Git 預設的 `helper-selector`（若選到 wincred，token 會寫入主機的 Windows 認證管理員）。DPAPI 綁定電腦與 Windows 帳號，換電腦後需重新登入一次。
- **多個 GitHub 帳號**：可重複登入加入多個帳號，或選擇登出。
- **repo 綁定帳號**：為 `workspace` 內的 repo 指定使用的帳號（`credential.username`），並可一併設定該 repo 的提交者名稱與 Email。未綁定的 repo 在有多個帳號時，存取遠端時會詢問要使用哪個帳號。
- **預設提交者身分**：設定 `data\.gitconfig` 的 `user.name` / `user.email`。
- **使用平常的瀏覽器登入**：沙盒會改寫 `USERPROFILE`／`LOCALAPPDATA`，直接開啟瀏覽器時 Chrome / Edge 會另開空白設定檔。GCM、VS Code 與支援 `BROWSER` 變數的 CLI 已改為以主機環境開啟瀏覽器。Claude Code 無法設定，登入時請把畫面上的網址複製到平常的瀏覽器。

### 🖱️ 操作方式

所有選單皆支援鍵盤與滑鼠：單擊移動焦點、再點一次或雙擊執行、滾輪上下移動、右鍵返回。需要用滑鼠選取複製畫面文字時，按 `[F8]` 開／關滑鼠模式（設定會保留）。

## 📁 目錄結構說明

```text
PortableDEV/
├── _src/
│   ├── app_android.ps1          # Android Command-line Tools 安裝模組
│   ├── app_claude.ps1           # Anthropic Claude Code 安裝模組
│   ├── app_git.ps1              # Portable Git 安裝模組
│   ├── app_llamacpp.ps1         # llama.cpp 安裝模組
│   ├── app_rust.ps1             # Rust（rustup / cargo）安裝模組
│   ├── app_uv.ps1               # uv 安裝模組
│   ├── app_vscode.ps1           # VS Code 安裝模組
│   ├── dev_build.ps1            # 單一執行檔 (Polyglot .bat) 打包工具
│   ├── dev_sandbox_audit.ps1    # 沙盒洩漏檢測（開發用，不打包）
│   ├── svc_ai_runtime.ps1       # 本地端 llama-server 背景服務、Port 避讓與 OpenCode 同步服務模組
│   ├── svc_claude.ps1           # Claude Code 選單、Remote Control、開機自動啟動、捷徑與 local-coder Skill
│   ├── svc_git.ps1              # Git 認證固定為 GCM、GitHub 多帳號登入／登出與 repo 綁定帳號
│   ├── svc_runtime.ps1          # 執行期環境服務（VS Code 可攜初始化與 Android 目錄聯接）
│   ├── sys_core.psm1            # 核心引擎（環境快照還原、斷點續傳下載、解壓安裝與工具調度器）
│   ├── sys_config.psd1          # 全域設定、工具定義、VRAM 參數檔位與預設 GGUF 模型清單
│   ├── sys_updater.ps1          # PortableDEV 版本更新檢查與下載模組
│   ├── ui_ai_manager.ps1        # 本地端 AI 模型管理中心
│   ├── ui_launcher.ps1          # 主選單、環境掛載進入點
│   ├── ui_toolkit.psm1          # 終端機 UI 與排版引擎
│   └── ui_tool_manager.ps1      # 工具管理中心
├── CHANGELOG.md                 # 版本更新日誌
├── README.md                    # 專案說明文件
├── start.bat                    # 開發模式啟動入口
│
├── apps/                        # [執行期自動產生] 各工具安裝目錄、集中化已安裝清單 (installed.json) 與下載快取 (_cache)
├── data/                        # [執行期自動產生] 沙盒家目錄（含 Temp）、state.json、launcher.json、llama_runtime.json、logs 與 agent.env
├── Models/                      # [執行期自動產生] 本地端 GGUF 模型檔與模型設定檔 (models.json)
└── workspace/                   # [執行期自動產生] 預設開發專案工作區
```

## 🚀 快速開始

1. 前往本專案的 [Releases](../../releases) 頁面，下載最新版的 `PortableDEV_x.x.x.bat`。
2. 將該檔案放入任意空白資料夾中（例如 `D:\PortableDEV\`）。
3. 雙擊執行 `PortableDEV_x.x.x.bat` 即可開始使用。

## 📱 簡易 Android 手機最佳化範例

以下是通用手機最佳化 Prompt，不限手機品牌（三星、小米、OPPO、Pixel、ASUS、Motorola 皆適用）。

只要把下方整段文字複製貼到任意 AI 對話視窗中，依照步驟操作 Android ADB 即可完成最佳化。

```text
你是一位精通 Android 系統底層與 ADB（Android Debug Bridge）優化的技術專家。我現在要透過電腦端的 `platform-tools`（ADB 環境），在不 Root 的情況下安全地停用手機內多餘的系統服務、遙測回報（Telemetry）、廣告追蹤與預載推廣軟體，以達到省電與減少背景喚醒的目的。

請嚴格依照以下 **四階段互動流程** 協助我操作，並確保所有給我的指令都能直接複製貼上到終端機（CMD / PowerShell / Terminal）執行：

### 第一階段：引導匯出清單
當我貼上這段指令給你時，請先給我檢查連線（`adb devices`）以及匯出目前所有已啟用套件清單（`adb shell pm list packages -e > enabled_packages.txt`）的指令，並提醒我開啟 USB 偵錯。接著等待我上傳或貼上 `enabled_packages.txt` 的內容。

### 第二階段：品牌識別與分類篩選指令
當我提供 `enabled_packages.txt` 後，請先從套件名稱判斷我的手機品牌與晶片平台（例如 Samsung、Xiaomi、OPPO/Realme、Pixel、ASUS、Motorola 等），並將可停用的項目分為兩類輸出給我：
1. **高安全性建議停用（可直接全選貼上執行）**：專門針對系統日誌回報、使用習慣分析、廣告追蹤 API、廠商推廣安裝器、Meta/第三方預載背景服務等。指令格式統一使用 `adb shell pm disable-user --user 0 <套件名稱>`。
2. **視個人習慣決定（選用省電項目）**：列出耗電但影響特定功能的套件（例如：數位健康、Google 助理語音喚醒、Android Auto、廠商桌面投影模式、內建瀏覽器或影音 App），讓我自行決定是否執行。
3. **核心防呆保護**：絕對不可列入會導致無法開機（Bootloop）、系統介面崩潰、通話簡訊異常、Google Play 服務（GMS）失效、WebView 閃退，或該品牌特有的核心實用功能（例如相機、指紋/臉部辨識、品牌經典快捷手勢）。

### 第三階段：錯誤排除與深度背景限制（Fallback 機制）
當我回報執行結果時，若部分套件出現 `Failure: package is non-disable` 或權限錯誤而無法停用，請依序提供以下替代方案：
1. 先嘗試改用 `adb shell pm uninstall -k --user 0 <套件名稱>` 移除。
2. 若系統韌體層依然阻擋移除，請改用 **AppOps 權限封鎖 + 休眠限制** 指令，剝奪其在背景執行與喚醒 CPU 的能力：
   - `adb shell cmd appops set <套件名稱> RUN_IN_BACKGROUND ignore`
   - `adb shell cmd appops set <套件名稱> RUN_ANY_IN_BACKGROUND ignore`
   - `adb shell cmd appops set <套件名稱> WAKE_LOCK ignore`
   - `adb shell am set-standby-bucket <套件名稱> restricted`
   - `adb shell am force-stop <套件名稱>`
   並告訴我如何透過 `cmd appops get <套件名稱>` 驗證設定是否成功寫入。

### 第四階段：收尾與一鍵還原備份
確認所有調整皆順利完成後，提醒我執行 `adb reboot` 重開機套用變更，並主動幫我把這次所有「已停用的套件（`pm enable`）」與「修改過權限的套件（`cmd appops reset`）」整理成一份**完整的一鍵還原指令備份**，方便我日後存檔。

現在，請先回覆我第一階段的準備與匯出指令。
```

## 📋 系統需求

* 作業系統：Windows 10 / Windows 11（需要 PowerShell 5.1 與 curl.exe）
* 架構：僅支援 Windows x64（沒有 ARM 系統可以測試）
* 權限需求：無需系統管理員權限

## 🤖 AI 輔助開發聲明

* 本專案的架構設計、程式碼撰寫與文件維護，絕大部分皆透過 AI 輔助生成，並經由人工審查與實際環境測試。
* 若在使用過程中發現任何非預期行為或潛在問題，歡迎透過 [Issues](../../issues) 回報與交流。

## 📄 授權條款

* 本專案採用 MIT License 授權。整合之第三方工具（Git、OpenJDK、uv、Rust、Node.js、llama.cpp、Android SDK、VS Code、Antigravity CLI、OpenAI Codex CLI、Claude Code、OpenCode）各自受其原始授權條款規範。