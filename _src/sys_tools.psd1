@{
    AppName = "可攜式開發環境啟動器"
    AppVer  = "0.4.2"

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
            Dir         = "PortableGit"
            RequiredFor = @("VSCode", "Shell", "Android")
            DependsOn   = @()
            Paths       = @("cmd", "usr\bin")
            VerifyCmd   = "git --version"
        }
        jdk17 = @{
            Category     = "Runtime"
            Order        = 20
            Name         = "OpenJDK 17 (Adoptium)"
            Installer    = "jdk"
            Dir          = "OpenJDK17"
            MajorVersion = 17
            RequiredFor  = @("Android")
            DependsOn    = @()
            Paths        = @("bin")
            Env          = @{ JAVA_HOME = "{APP}" }
            VerifyCmd    = "java -version"
        }
        jdk25 = @{
            Category     = "Runtime"
            Order        = 30
            Name         = "OpenJDK 25 (Adoptium)"
            Installer    = "jdk"
            Dir          = "OpenJDK25"
            MajorVersion = 25
            RequiredFor  = @("VSCode", "Shell")
            DependsOn    = @()
            Paths        = @("bin")
            Env          = @{ JAVA_HOME = "{APP}" }
            VerifyCmd    = "java -version"
        }
        uv = @{
            Category    = "Runtime"
            Order       = 40
            Name        = "uv (Python Manager)"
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
        nodejs = @{
            Category    = "Runtime"
            Order       = 50
            Name        = "Node.js LTS"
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
        android = @{
            Category    = "Editor"
            Order       = 60
            Name        = "Android CLI"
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
            Dir         = "VSCode"
            RequiredFor = @("VSCode")
            DependsOn   = @()
            Paths       = @("bin")
            Env         = @{ VSCODE_PORTABLE = "{DATA}\vscode" }
            VerifyCmd   = "code --version"
        }
        agy = @{
            Category    = "Agent"
            Order       = 80
            Name        = "Antigravity CLI"
            Dir         = "Antigravity"
            RequiredFor = @("VSCode", "Shell")
            DependsOn   = @()
            Paths       = @("")
            Env         = @{ GEMINI_CLI_HOME = "{DATA}\agy-home" }
            VerifyCmd   = "agy --version"
        }
        codex = @{
            Category    = "Agent"
            Order       = 90
            Name        = "OpenAI Codex CLI"
            Dir         = "Codex"
            RequiredFor = @("VSCode", "Shell")
            DependsOn   = @()
            Paths       = @("")
            Env         = @{}
            VerifyCmd   = "codex -V"
        }
        opencode = @{
            Category    = "Agent"
            Order       = 100
            Name        = "OpenCode"
            Dir         = "OpenCode"
            RequiredFor = @("VSCode", "Shell")
            DependsOn   = @()
            Paths       = @("")
            Env         = @{}
            VerifyCmd   = "opencode --version"
        }
    }
}