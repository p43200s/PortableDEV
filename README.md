# PortableDEV — 可攜式開發環境啟動器

**PortableDEV** 是專為 Windows 設計的輕量、免安裝、沙盒隔離式開發環境整合工具。無需系統管理員權限，也不會寫入系統環境變數或登錄檔；只需將資料夾放入隨身碟或雲端硬碟，就能在任意 Windows 電腦上隨插即用。

系統採用按需裝配與狀態驅動的環境注入設計，啟動終端機或編輯器時不會進行任何非預期下載，唯有在「工具管理中心」已安裝且設為「啟用」的工具才會動態掛載至當前工作階段，確保啟動速度並維持環境變數乾淨無衝突。同時內建**本地端 LLM 推論引擎與模型管理中心**，可在支援 GPU 加速的電腦上隨插即用離線 AI 輔助開發，並具備啟動器自動更新檢查機制。

## 🎯 開發動機與應用場景

由於個人不希望偶爾使用的開發工具散落並污染 Windows 系統環境，因此將常用工具整合進單一沙盒啟動器中。目前主要應用於**輕量級工具開發**、**雲端與本地端終端機 AI Agent 協作**以及 **Android ADB 系統調校**。

例如搭配近期流行的 [Clean Your TV](https://github.com/Gathin23/cleanyourtv)，即使不依賴 AI 工具，也能直接啟動本專案的 Android 除錯環境，透過 `adb` 指令手動為 Android TV 進行系統精簡與最佳化。

## 🧰 整合工具清單

所有工具皆直接從官方 API 或 GitHub Releases 取得最新版本，並可於 `[U] 工具管理中心` 自由安裝、更新、切換啟用／停用或移除：

| 分類 | 名稱 | 官方來源 | 說明與整合應用 |
| :--- | :--- | :--- | :--- |
| **Core** | **Portable Git** | [Git for Windows](https://gitforwindows.org/) | 提供完整的 Git 版本控制與 Bash 指令列環境；自動設定沙盒家目錄，避免 `.gitconfig` 殘留於宿主機。 |
| **Runtime** | **OpenJDK 17** | [Eclipse Adoptium](https://adoptium.net/) | 長期支援版（LTS）Java 開發套件；專供 **Android 除錯環境**掛載為 `JAVA_HOME`，確保 Android CLI 穩定相容。 |
| **Runtime** | **OpenJDK 25** | [Eclipse Adoptium](https://adoptium.net/) | 最新版 Java 開發套件；作為**開發環境（VS Code / CMD / PowerShell）**的預設 `JAVA_HOME`，供日常編譯與語言伺服器使用。 |
| **Runtime** | **uv** | [astral-sh/uv](https://github.com/astral-sh/uv) | Rust 編寫的高速 Python 版本與套件管理器；自動將受管 Python 與虛擬環境快取隔離於 `data\.uv` 目錄中，並建立相對路徑指令轉發器。 |
| **Runtime** | **Node.js LTS** | [Node.js](https://nodejs.org/) | 長期支援版 JavaScript 執行環境；將全域套件（`npm -g`）與快取路徑導向 `data\.npm-global`，支援各類前端工具運作。 |
| **Runtime** | **llama.cpp** | [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp) | 本地端 LLM 推論引擎（`llama-server`）；支援 **CUDA 12 / CUDA 13 / Vulkan** 三種運算後端，由 `[L]` 與 `[M]` 本地端 AI 管理中心統一控制啟停與模型掛載。 |
| **Editor** | **Android CLI** | [Android Developers](https://developer.android.com/) | Android 官方命令列工具組；自動解析官方倉庫版本並預裝 `platform-tools`（內含 `adb` 與 `fastboot`），免裝 Android Studio 即可連接裝置除錯。 |
| **Editor** | **VS Code** | [Visual Studio Code](https://code.visualstudio.com/) | 輕量級跨平台程式碼編輯器；自動啟用可攜模式（`VSCODE_PORTABLE`），預裝繁體中文語系與 Python 擴充套件，並於啟動時動態同步沙盒內的 JDK 與 Python 路徑。 |
| **Agent** | **Antigravity CLI** | [Antigravity](https://antigravity.google/) | Google Gemini 終端機 AI 程式碼助手；認證與設定檔隔離儲存於 `data\agy-home` 目錄內，可隨時切換啟用狀態。 |
| **Agent** | **OpenAI Codex CLI** | [openai/codex](https://github.com/openai/codex) | OpenAI 官方終端機 AI 程式設計代理（原生二進位執行檔）；支援 x64 與 ARM64 架構自動偵測與隔離運作。 |
| **Agent** | **Claude Code** | [Anthropic](https://docs.anthropic.com/) | Anthropic 官方終端機 AI 程式開發代理（原生獨立執行檔，免 Node.js）；具備官方 SHA-256 校驗，登入與設定隔離於 `data\.claude`。 |
| **Agent** | **OpenCode** | [anomalyco/opencode](https://github.com/anomalyco/opencode) | 開源終端機 AI 程式設計代理；支援多模型供應商切換，且自動與本地端 `llama.cpp` 推論服務同步組態。 |

### 🧠 本地端 AI 推論與模型管理（`[M]` 與 `[L]`）

- **三種 GPU 運算後端**：安裝 `llama.cpp` 時可依顯示卡選擇 **CUDA 12**、**CUDA 13**（自動下載並合併對應 `cudart` 執行庫）或通用 **Vulkan** 後端（僅支援 x64 系統）。
- **精選 GGUF 模型庫與自訂網址**：內建 **Gemma 4 26B A4B**、**Qwen3-Coder-30B-A3B**、**DeepSeek-R1-Distill-Qwen-7B** 與 **Devstral-Small 24B** 推薦清單，亦支援輸入任意 `.gguf` 直連網址（自動轉換 Hugging Face `/blob/` 連結）永久儲存於 `Models\models.json`。
- **四檔硬體 VRAM 預設集**：可依顯卡記憶體容量在 **8G**、**8~16G**、**16~24G** 與 **大於 24G** 之間一鍵切換，自動配置 GPU 卸載層數（`-ngl`）、上下文長度（`-c`）與 KV 快取量化格式。
- **智慧資源守護與 OpenCode 連動**：啟動服務時自動偵測並避讓已占用的 Port，將本地端 OpenAI 相容端點同步寫入 `opencode.json`；關閉啟動器視窗時自動終止背景推論程序並釋放隨身碟檔案鎖定。

### 🔑 AI Agent 共用金鑰隔離機制

若不希望在每台電腦重複登入雲端 AI Agent，可將 `data\agent.env.example` 複製為 `data\agent.env` 並填入 API 金鑰（如 `OPENAI_API_KEY`、`ANTHROPIC_API_KEY`、`GEMINI_API_KEY`）。每當啟動環境且掛載任一 `Agent` 類工具時，系統會自動將金鑰注入該終端機工作階段，完全不會寫入宿主機系統環境變數。

## 📁 目錄結構說明

```text
PortableDEV/
├── _src/                        # 扁平化原始碼目錄（核心模組、無閃爍介面、執行期服務與客製安裝器）
│   ├── app_android.ps1          # Android Command-line Tools 與 platform-tools 安裝模組
│   ├── app_claude.ps1           # Anthropic Claude Code 原生執行檔與 SHA-256 校驗安裝模組
│   ├── app_git.ps1              # Portable Git 安裝與版本查詢模組
│   ├── app_llamacpp.ps1         # llama.cpp 多運算後端（CUDA 12/13、Vulkan）安裝模組
│   ├── app_uv.ps1               # uv 與受管 Python 相對路徑轉發器安裝模組
│   ├── app_vscode.ps1           # VS Code 可攜版與擴充套件安裝模組
│   ├── svc_ai_runtime.ps1       # 本地端 llama-server 背景服務生命週期、Port 避讓與 OpenCode 同步服務
│   ├── svc_runtime.ps1          # 統一執行期環境服務（VS Code 可攜初始化／啟動與 Android .android 目錄聯接）
│   ├── sys_core.psm1            # 核心引擎（環境快照還原、斷點續傳下載、解壓安裝原語與宣告式工具調度器）
│   ├── sys_tools.psd1           # 全域設定、工具定義、VRAM 參數檔位與預設 GGUF 模型清單
│   ├── sys_updater.ps1          # PortableDEV 自動版本更新檢查與下載模組
│   ├── ui_ai_manager.ps1        # 本地端 AI 管理中心（GGUF 模型下載／單選啟用／編輯／刪除／VRAM 檔位切換）
│   ├── ui_launcher.ps1          # 主選單、環境掛載進入點與推論服務生命週期守護
│   ├── ui_toolkit.psm1          # 統一終端機 UI 互動與排版引擎（單選／多選分頁選單與游標確認元件）
│   └── ui_updater.ps1           # 工具管理中心（秒開列表、線上版本快取、批次安裝／切換／移除）
├── CHANGELOG.md                 # 版本更新日誌
├── README.md                    # 專案說明文件
├── start.bat                    # 開發模式啟動入口
│
├── apps/                        # [執行期自動產生] 各工具安裝目錄、集中化已安裝清單 (installed.json) 與下載快取 (_cache)
├── data/                        # [執行期自動產生] 沙盒家目錄、state.json、llama_runtime.json、logs 與 agent.env
├── Models/                      # [執行期自動產生] 本地端 GGUF 模型檔與模型設定檔 (models.json)
└── workspace/                   # [執行期自動產生] 預設開發專案工作區
```

## 🚀 快速開始

### 方式一：下載封裝檔（推薦一般使用者）

1. 前往本專案的 [Releases](../../releases) 頁面，下載最新版的 `PortableDEV_x.x.x.bat`。
2. 將該檔案放入任意空白資料夾中（例如 `D:\PortableDEV\`）。
3. 雙擊執行 `PortableDEV_x.x.x.bat`，進入 `[U] 工具管理中心`：
   - 使用方向鍵 `↑` `↓` 移動游標，按 `Space` 或 `Enter` 勾選所需工具，移至底部確認即可批次安裝。
   - 按 `C` 可向官方來源查詢所有工具最新版本（結果自動快取 30 分鐘）；按 `A` 可一鍵更新所有已安裝項目。
   - 按 `T` 可快速切換工具的「啟用／停用」狀態；按 `Delete` 可徹底移除工具目錄；按 `X` 可清理下載快取與舊版殘留資料夾。
4. 若需使用本地端 AI，安裝 `llama.cpp` 後前往 `[M] 本地端 AI 管理` 下載並啟用模型，再於主選單按 `[L] 啟動/停止 Llama` 即可啟動背景推論服務。
5. 於主選單選擇欲啟動的環境項目（`[1]~[4]`）即可秒速進入工作區。

### 方式二：原始碼執行（推薦開發者）

1. Clone 本儲存庫：

```bash
git clone https://github.com/p43200s/PortableDEV
cd PortableDEV
```

2. 執行根目錄下的 `start.bat` 即可開啟啟動器主選單。

## 📱 簡易 Android 手機最佳化範例

以下是通用版 Android ADB 優化 Prompt，不限手機品牌（三星、小米、OPPO、Pixel、ASUS、Motorola 皆適用）。

只要把下方整段文字複製貼到 AI 對話中，依照步驟，附上自己手機匯出的 `enabled_packages.txt` 檔案即可：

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
* 架構：x64 / ARM64（支援雙架構自動偵測；本地端 `llama.cpp` 推論引擎僅支援 Windows x64）
* 權限需求：無需系統管理員權限

## 🤖 AI 輔助開發聲明

* 本專案的架構設計、程式碼撰寫與文件維護，絕大部分皆透過 AI 輔助生成，並經由人工審查與實際環境測試。
* 若在使用過程中發現任何非預期行為或潛在問題，歡迎透過 [Issues](../../issues) 回報與交流。

## 📄 授權條款

* 本專案採用 MIT License 授權。整合之第三方工具（Git、OpenJDK、uv、Node.js、llama.cpp、Android SDK、VS Code、Antigravity CLI、OpenAI Codex CLI、Claude Code、OpenCode）各自受其原始授權條款規範。