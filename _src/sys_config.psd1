@{
    AppName = "可攜式開發環境啟動器"
    AppVer  = "0.6.2"

    # 定義分類顯示名稱與篩選循環順序
    Categories = @{
        Core    = @{ Label = "僅核心工具";   Order = 10 }
        Runtime = @{ Label = "僅執行環境";   Order = 20 }
        Editor  = @{ Label = "僅編輯器";     Order = 30 }
        Agent   = @{ Label = "僅 AI Agent";  Order = 40 }
    }

    Tools = @{
        git = @{
            Category    = "Core"
            Order       = 10
            Name        = "Portable Git"
            Desc        = "分散式版本控制系統與 Git Bash / Unix 常用指令集"
            Installer   = "git"
            Dir         = "PortableGit"
            RequiredFor = @("VSCode", "Shell", "Android")
            DependsOn   = @()
            Paths       = @("cmd", "usr\bin")
            # Git Credential Manager 預設寫入 Windows 認證管理員（主機）；改以 DPAPI 加密檔存於沙盒
            Env         = @{
                GCM_CREDENTIAL_STORE = "dpapi"
                GCM_DPAPI_STORE_PATH = "{DATA}\.gcm\store"
            }
            VerifyCmd   = "git --version"
        }
        jdk17 = @{
            Category     = "Runtime"
            Order        = 20
            Name         = "OpenJDK 17 (Adoptium)"
            Desc         = "Java 17 LTS 開發套件（Android CLI 與舊版專案專用執行環境）"
            SourceType   = "AdoptiumApi"
            MajorVersion = 17
            InstallType  = "NestedDir"
            Dir          = "OpenJDK17"
            RequiredFor  = @("Android")
            DependsOn    = @()
            Paths        = @("bin")
            Env          = @{
                JAVA_HOME        = "{APP}"
                JDK_JAVA_OPTIONS = '-Duser.home="{DATA}"'
                GRADLE_USER_HOME = "{DATA}\.gradle"
            }
            VerifyCmd    = "java -version"
        }
        jdk25 = @{
            Category     = "Runtime"
            Order        = 30
            Name         = "OpenJDK 25 (Adoptium)"
            Desc         = "最新 Java 25 開發套件（預設掛載於 VS Code、CMD 與 PowerShell）"
            SourceType   = "AdoptiumApi"
            MajorVersion = 25
            InstallType  = "NestedDir"
            Dir          = "OpenJDK25"
            RequiredFor  = @("VSCode", "Shell")
            DependsOn    = @()
            Paths        = @("bin")
            Env          = @{
                JAVA_HOME        = "{APP}"
                JDK_JAVA_OPTIONS = '-Duser.home="{DATA}"'
                GRADLE_USER_HOME = "{DATA}\.gradle"
            }
            VerifyCmd    = "java -version"
        }
        uv = @{
            Category    = "Runtime"
            Order       = 40
            Name        = "uv (Python Manager)"
            Desc        = "Rust 打造的高速 Python 套件與虛擬環境管理器（含受管 Python）"
            Installer   = "uv"
            Dir         = "UV"
            RequiredFor = @("VSCode", "Shell", "Android")
            DependsOn   = @()
            Paths       = @("", "{DATA}\.local\bin")
            Env         = @{
                UV_CACHE_DIR          = "{DATA}\.uv\cache"
                UV_PYTHON_INSTALL_DIR = "{DATA}\.uv\python"
                UV_PYTHON_BIN_DIR     = "{DATA}\.local\bin"
                UV_TOOL_DIR           = "{DATA}\.uv\tools"
                UV_TOOL_BIN_DIR       = "{DATA}\.local\bin"
            }
            VerifyCmd   = "python --version"
        }
        rust = @{
            Category    = "Runtime"
            Order       = 45
            Name        = "Rust (rustup)"
            Desc        = "Rust 穩定版工具鏈：rustup / cargo / rustc / rustfmt / clippy（GNU 自帶連結器免安裝，或 MSVC 工具鏈）"
            Installer   = "rust"
            Dir         = "Rust"
            RequiredFor = @("VSCode", "Shell")
            DependsOn   = @()
            Paths       = @("cargo\bin")
            Env         = @{
                RUSTUP_HOME = "{APP}\rustup"
                CARGO_HOME  = "{APP}\cargo"
            }
            VerifyCmd   = "rustc --version"
        }
        nodejs = @{
            Category    = "Runtime"
            Order       = 50
            Name        = "Node.js LTS"
            Desc        = "JavaScript / TypeScript 執行環境與 npm 全域套件管理工具"
            SourceType  = "NodeIndex"
            InstallType = "NestedDir"
            DirFilter   = "node-*"
            Dir         = "NodeJS"
            RequiredFor = @("VSCode", "Shell")
            DependsOn   = @()
            Paths       = @("", "{DATA}\.npm-global")
            Env         = @{
                NPM_CONFIG_PREFIX = "{DATA}\.npm-global"
                NPM_CONFIG_CACHE  = "{DATA}\.npm-cache"
                XDG_CONFIG_HOME   = "{DATA}\.config"
            }
            VerifyCmd   = "node -v"
        }
        llamacpp = @{
            Category    = "Runtime"
            Order       = 55
            Name        = "llama.cpp"
            Desc        = "本地端 LLM 推論引擎 llama-server（CUDA 12 / CUDA 13 / Vulkan 三種後端擇一，由 [M] 本地端 AI 管理中心控制啟停）"
            Installer   = "llamacpp"
            Dir         = "LlamaCpp"
            RequiredFor = @("VSCode", "Shell")
            DependsOn   = @()
            Paths       = @("")
            Env         = @{}
            VerifyCmd   = "llama-server --version"
        }
        android = @{
            Category    = "Editor"
            Order       = 60
            Name        = "Android CLI"
            Desc        = "Android SDK 命令列工具組、sdkmanager 與 ADB / Fastboot 除錯工具"
            Installer   = "android"
            Dir         = "Android"
            RequiredFor = @("Android")
            DependsOn   = @("jdk17")
            Paths       = @("cmdline-tools\latest", "cmdline-tools\latest\bin", "emulator", "platform-tools")
            Env         = @{
                ANDROID_HOME      = "{APP}"
                ANDROID_SDK_HOME  = "{DATA}"
                ANDROID_USER_HOME = "{DATA}\.android"
                ADB_VENDOR_KEYS   = "{DATA}\.android\adbkey"
            }
            VerifyCmd   = "android --version"
        }
        vscode = @{
            Category    = "Editor"
            Order       = 70
            Name        = "VS Code"
            Desc        = "可攜式程式碼編輯器（預裝繁體中文語系與 Python 擴充套件）"
            Installer   = "vscode"
            Dir         = "VSCode"
            RequiredFor = @("VSCode")
            DependsOn   = @()
            Paths       = @("bin")
            Env         = @{ VSCODE_PORTABLE = "{DATA}\vscode" }
            VerifyCmd   = "code --version"
        }
        agy = @{
            Category      = "Agent"
            Order         = 80
            Name          = "Antigravity CLI"
            Desc          = "Google Gemini 終端機 AI 程式碼助手（設定獨立儲存於 data\agy-home）"
            SourceType    = "JsonManifest"
            ManifestUrl   = "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/{PLATFORM}.json"
            PlatformMap   = @{ x64 = "windows_amd64"; arm64 = "windows_arm64" }
            InstallType   = "DirectCopy"
            TargetExeName = "agy.exe"
            Dir           = "Antigravity"
            RequiredFor   = @("VSCode", "Shell")
            DependsOn     = @()
            Paths         = @("")
            Env           = @{ GEMINI_CLI_HOME = "{DATA}\agy-home" }
            VerifyCmd     = "agy --version"
        }
        codex = @{
            Category      = "Agent"
            Order         = 90
            Name          = "OpenAI Codex CLI"
            Desc          = "OpenAI 官方命令列 AI 程式開發與自動化代理工具"
            SourceType    = "GitHubTag"
            Repo          = "openai/codex"
            TagStripRegex = "^(rust-)?v"
            AssetPattern  = "codex-{TARGET}.exe.zip"
            TargetMap     = @{ x64 = "x86_64-pc-windows-msvc"; arm64 = "aarch64-pc-windows-msvc" }
            InstallType   = "SingleBinary"
            ExeFilter     = "codex*.exe"
            TargetExeName = "codex.exe"
            Dir           = "Codex"
            RequiredFor   = @("VSCode", "Shell")
            DependsOn     = @()
            Paths         = @("")
            Env           = @{ CODEX_HOME = "{DATA}\.codex" }
            VerifyCmd     = "codex -V"
        }
        claude = @{
            Category    = "Agent"
            Order       = 95
            Name        = "Claude Code"
            Desc        = "Anthropic 官方終端機 AI 程式開發代理（原生執行檔免 Node.js；登入與設定儲存於 data\.claude）"
            Installer   = "claude"
            Dir         = "ClaudeCode"
            RequiredFor = @("VSCode", "Shell")
            DependsOn   = @()
            Paths       = @("")
            Env         = @{
                DISABLE_AUTOUPDATER         = "1"
                DISABLE_INSTALLATION_CHECKS = "1"
                CLAUDE_CODE_GIT_BASH_PATH   = "{DATA}\..\apps\PortableGit\bin\bash.exe"
            }
            VerifyCmd   = "claude --version"
        }
        opencode = @{
            Category      = "Agent"
            Order         = 100
            Name          = "OpenCode"
            Desc          = "開源多模型支援的終端機 AI 程式設計代理（TUI 互動介面）"
            SourceType    = "GitHubTag"
            Repo          = "anomalyco/opencode"
            TagStripRegex = "^v"
            AssetPattern  = "opencode-windows-{ARCH}.zip"
            InstallType   = "SingleBinary"
            ExeFilter     = "opencode*.exe"
            TargetExeName = "opencode.exe"
            Dir           = "OpenCode"
            RequiredFor   = @("VSCode", "Shell")
            DependsOn     = @()
            Paths         = @("")
            Env           = @{ XDG_CONFIG_HOME = "{DATA}\.config" }
            VerifyCmd     = "opencode --version"
        }
    }

    # ==========================================================================
    # 本地端 AI（llama.cpp）預設設定 —— Models\models.json 偵測不到時由此初始化
    # ==========================================================================
    AiRuntime = @{
        Host             = "127.0.0.1"
        PreferredPort    = 8080
        PortScanRange    = 50
        ApiKey           = "sk-local-portabledev"
        DefaultProfile   = "12_16G"
        HealthTimeoutSec = 240
    }

    # 四檔硬體 VRAM 預設集（Key 為 models.json 的 ActiveProfileKey）
    VramProfiles = @{
        "8G" = @{
            Order = 10; Label = "8G"
            GpuLayers = 24; CtxSize = 16384; OutputLimit = 8192; FlashAttn = "on"; CacheTypeK = "q8_0"; CacheTypeV = "q8_0"; Parallel = 1; Temp = 0.25; RepeatPenalty = 1.05
            Desc = "部分卸載、16K 上下文；MoE 模型採混合推論"
        }
        "12_16G" = @{
            Order = 20; Label = "12~16G"
            GpuLayers = 99; CtxSize = 32768; OutputLimit = 12288; FlashAttn = "on"; CacheTypeK = "q8_0"; CacheTypeV = "q8_0"; Parallel = 1; Temp = 0.25; RepeatPenalty = 1.05
            Desc = "全顯卡加速、32K 上下文"
        }
        "20_24G" = @{
            Order = 30; Label = "20~24G"
            GpuLayers = 99; CtxSize = 65536; OutputLimit = 16384; FlashAttn = "on"; CacheTypeK = "q8_0"; CacheTypeV = "q8_0"; Parallel = 1; Temp = 0.25; RepeatPenalty = 1.05
            Desc = "全顯卡加速、q8_0 KV 快取、64K 超長上下文"
        }
        "32G" = @{
            Order = 40; Label = "32G 以上"
            GpuLayers = 99; CtxSize = 131072; OutputLimit = 32768; FlashAttn = "on"; CacheTypeK = "q8_0"; CacheTypeV = "q8_0"; Parallel = 1; Temp = 0.25; RepeatPenalty = 1.05
            Desc = "專業卡或雙卡環境：128K 極長上下文，適合大型專案重構"
        }
    }

    # 預設推薦 GGUF 模型（Q4_K_M 量化；Url 為 Hugging Face 直連網址）
    DefaultModels = @(
        @{
            Id       = "gemma4-26b-a4b"
            Name     = "Gemma 4 26B A4B (Q4_K_M)"
            Desc     = "Google 最新 MoE 架構，推理速度極快且邏輯嚴謹（約 16.6GB）"
            FileName = "gemma-4-26B-A4B-it-UD-Q4_K_M.gguf"
            Url      = "https://huggingface.co/unsloth/gemma-4-26B-A4B-it-GGUF/resolve/main/gemma-4-26B-A4B-it-UD-Q4_K_M.gguf"
        }
        @{
            Id       = "qwen3-coder-30b-a3b"
            Name     = "Qwen3-Coder-30B-A3B (Q4_K_M)"
            Desc     = "阿里雲專為程式設計打造的 MoE 程式碼模型（約 18.6GB）"
            FileName = "Qwen3-Coder-30B-A3B-Instruct-Q4_K_M.gguf"
            Url      = "https://huggingface.co/unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF/resolve/main/Qwen3-Coder-30B-A3B-Instruct-Q4_K_M.gguf"
        }
        @{
            Id       = "deepseek-r1-distill-qwen-7b"
            Name     = "DeepSeek-R1-Distill-Qwen-7B (Q4_K_M)"
            Desc     = "具備深度思維鏈（CoT）推理能力的輕量模型（約 4.7GB）"
            FileName = "DeepSeek-R1-Distill-Qwen-7B-Q4_K_M.gguf"
            Url      = "https://huggingface.co/unsloth/DeepSeek-R1-Distill-Qwen-7B-GGUF/resolve/main/DeepSeek-R1-Distill-Qwen-7B-Q4_K_M.gguf"
        }
        @{
            Id       = "devstral-small-24b"
            Name     = "Devstral-Small 24B (Q4_K_M)"
            Desc     = "Mistral 專為 SWE-Agent 訓練的軟體工程代理模型（約 14.3GB）"
            FileName = "Devstral-Small-2-24B-Instruct-2512-Q4_K_M.gguf"
            Url      = "https://huggingface.co/unsloth/Devstral-Small-2-24B-Instruct-2512-GGUF/resolve/main/Devstral-Small-2-24B-Instruct-2512-Q4_K_M.gguf"
        }
        @{
            Id       = "qwen4-35b-a3b"
            Name     = "Qwen4-35B-A3B (Q4_K_M)"
            Desc     = "阿里雲 Qwen4 MoE（35B 總參數 / 3B 啟用），適合搭配 Claude Code 擔任本機寫碼模型（約 34.7GB）"
            FileName = "Qwen4-35B-A3B-Q4_K_M.gguf"
            Url      = "https://huggingface.co/bartowski/Qwen4-35B-A3B-GGUF/resolve/main/Qwen4-35B-A3B-Q4_K_M.gguf"
        }
    )

    # 0.6.0 之前的 models.json 沒有 SeededDefaults 欄位，視為已植入以下預設模型（之後新增的預設模型才會自動補入）
    LegacySeededModels = @("gemma4-26b-a4b", "qwen3-coder-30b-a3b", "deepseek-r1-distill-qwen-7b", "devstral-small-24b")
}
