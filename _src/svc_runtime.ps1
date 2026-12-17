# ==============================================================================
# svc_runtime.ps1 - 統一執行期環境服務（VS Code 可攜環境與 Android 金鑰沙盒同步）
# ==============================================================================

param(
    [string]$RootDir = $env:PORTABLE_DEV_ROOT,
    [Parameter(Mandatory)]
    [ValidateSet("vscode", "android")]
    [string]$Target,
    [ValidateSet("init", "launch", "sync")]
    [string]$Action = "launch",
    [string]$WorkspaceDir = ""
)

$ErrorActionPreference = "Stop"
if ([string]::IsNullOrWhiteSpace($RootDir)) {
    $RootDir = Split-Path -Parent $PSScriptRoot
}
if ([string]::IsNullOrWhiteSpace($WorkspaceDir)) {
    $WorkspaceDir = Join-Path $RootDir "workspace"
}

# ==============================================================================
# VS Code 可攜式執行期服務
# ==============================================================================

function Initialize-VSCodeDataDirs {
    param([string]$TargetRootDir)

    $dataDir       = Join-Path $TargetRootDir "data\vscode"
    $userDataDir   = Join-Path $dataDir "user-data"
    $extensionsDir = Join-Path $dataDir "extensions"
    $userConfigDir = Join-Path $userDataDir "User"

    foreach ($dir in @($dataDir, $userDataDir, $extensionsDir, $userConfigDir)) {
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
    }

    $argvFile = Join-Path $userConfigDir "argv.json"
    if (-not (Test-Path -LiteralPath $argvFile)) {
        Write-JsonData -Path $argvFile -Data @{
            "enable-crash-reporter" = $false
            "locale"                = "zh-tw"
        } -Depth 3
    }

    return @{
        DataDir       = $dataDir
        UserDataDir   = $userDataDir
        ExtensionsDir = $extensionsDir
        UserConfigDir = $userConfigDir
    }
}

function Sync-VSCodeSettings {
    param(
        [string]$TargetRootDir,
        [string]$UserConfigDir,
        [string]$TargetWorkspaceDir
    )

    if (-not (Test-Path -LiteralPath $TargetWorkspaceDir)) {
        New-Item -ItemType Directory -Path $TargetWorkspaceDir -Force | Out-Null
    }

    $settingsFile  = Join-Path $UserConfigDir "settings.json"
    $uvPyRoot      = Join-Path $TargetRootDir "data\.uv\python"
    $uvPyExe       = Get-UvPythonExe -RootDir $TargetRootDir
    $pythonExePath = if ($uvPyExe) { [System.IO.Path]::GetFullPath($uvPyExe.FullName) } else { "python" }

    $cfg = Read-JsonData -Path $settingsFile

    if (-not [string]::IsNullOrWhiteSpace($env:JAVA_HOME) -and (Test-Path -LiteralPath $env:JAVA_HOME)) {
        $javaHomePath = [System.IO.Path]::GetFullPath($env:JAVA_HOME)
        $jdkLeafName  = Split-Path -Leaf $javaHomePath
        $runtimeName  = if ($jdkLeafName -match '17') {
            "JavaSE-17"
        } elseif ($jdkLeafName -match '(\d+)') {
            "JavaSE-$($Matches[1])"
        } else {
            "JavaSE-25"
        }

        $cfg["java.jdt.ls.java.home"] = $javaHomePath
        $cfg["java.configuration.runtimes"] = @(
            @{
                name    = $runtimeName
                path    = $javaHomePath
                default = $true
            }
        )
    } else {
        $cfg.Remove("java.jdt.ls.java.home")
        $cfg.Remove("java.configuration.runtimes")
    }

    if (Test-Path -LiteralPath $uvPyRoot) {
        $cfg["python-envs.globalSearchPaths"] = @([System.IO.Path]::GetFullPath($uvPyRoot))
    } else {
        $cfg.Remove("python-envs.globalSearchPaths")
    }
    $cfg["python-envs.defaultEnvManager"]         = "ms-python.python:system"
    $cfg["python.defaultInterpreterPath"]         = $pythonExePath
    $cfg["python.terminal.activateEnvironment"]   = $true

    $cfg["terminal.integrated.inheritEnv"]        = $true
    $cfg["terminal.integrated.cwd"]               = [System.IO.Path]::GetFullPath($TargetWorkspaceDir)
    $cfg["powershell.enableProfileLoading"]     = $false
    # 外部連結（含 GitHub / Microsoft 帳號登入）改由 explorer.exe 轉交主機桌面程序開啟，使用平常的瀏覽器與其登入狀態；
    # 直接開啟會繼承沙盒的 USERPROFILE / LOCALAPPDATA，Chrome / Edge 會另開一個空白設定檔。使用者自訂其他瀏覽器時不覆寫
    $explorerExe = Join-Path $env:SystemRoot "explorer.exe"
    $curBrowser  = [string]$cfg["workbench.externalBrowser"]
    if ([string]::IsNullOrWhiteSpace($curBrowser) -or $curBrowser -match '\\explorer\.exe$') {   # 換電腦時 Windows 目錄可能不同，每次更新
        $cfg["workbench.externalBrowser"] = $explorerExe
    }
    $cfg["update.mode"]                           = "none"
    $cfg["telemetry.telemetryLevel"]              = "off"

    Write-JsonData -Path $settingsFile -Data $cfg -Depth 5
}

function Start-VSCodeRuntime {
    param(
        [string]$TargetRootDir,
        [string]$TargetWorkspaceDir
    )

    $vscodeMeta = Get-ToolMeta -RootDir $TargetRootDir -ToolKey "vscode"
    $codeExe    = Join-Path $TargetRootDir "apps\$($vscodeMeta.Dir)\Code.exe"
    if (-not (Test-Path -LiteralPath $codeExe)) {
        throw "找不到 VS Code 執行檔 ($codeExe)，請先至 [U] 工具管理中心 安裝 VS Code。"
    }

    $vsPaths = Initialize-VSCodeDataDirs -TargetRootDir $TargetRootDir
    $env:VSCODE_PORTABLE = $vsPaths.DataDir

    Sync-VSCodeSettings -TargetRootDir $TargetRootDir -UserConfigDir $vsPaths.UserConfigDir -TargetWorkspaceDir $TargetWorkspaceDir

    $pathMarker    = Join-Path $vsPaths.DataDir "last_root.txt"
    $lastRoot      = if (Test-Path -LiteralPath $pathMarker) { (Get-Content -LiteralPath $pathMarker -First 1 -Encoding UTF8).Trim() } else { "" }
    $langPackCache = Join-Path $vsPaths.UserDataDir "languagepacks.json"

    if ($lastRoot -ne $TargetRootDir) {
        Write-Status -Level "INFO" -Message "偵測到首次啟動或路徑變更，正在初始化 VS Code 語系快取..."
        Remove-Item -LiteralPath (Join-Path $vsPaths.UserDataDir "clp") -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $langPackCache -Force -ErrorAction SilentlyContinue
        Remove-Item -Path (Join-Path $vsPaths.UserConfigDir "globalStorage\state.vscdb*") -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath (Join-Path $vsPaths.UserConfigDir "workspaceStorage") -Recurse -Force -ErrorAction SilentlyContinue

        if (Test-Path -LiteralPath $codeExe) {
            $warmupArgs = @(
                "--user-data-dir `"$($vsPaths.UserDataDir)`"",
                "--extensions-dir `"$($vsPaths.ExtensionsDir)`"",
                "--locale zh-tw"
            )
            $proc = Start-Process -FilePath $codeExe -ArgumentList $warmupArgs -PassThru -WindowStyle Minimized
            for ($i = 0; $i -lt 20; $i++) {
                Start-Sleep -Milliseconds 500
                if (Test-Path -LiteralPath $langPackCache) {
                    Start-Sleep -Seconds 1
                    break
                }
            }
            if ($proc -and -not $proc.HasExited) {
                Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                Get-Process -Name "Code" -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $codeExe } | Stop-Process -Force -ErrorAction SilentlyContinue
            }
        }

        $utf8NoBom = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllText($pathMarker, $TargetRootDir, $utf8NoBom)
    }

    Write-Status -Level "INFO" -Message "2 秒後自動啟動 VS Code..."
    Start-Sleep -Seconds 2

    $argStr = "/c start `"`" `"$codeExe`" `"$TargetWorkspaceDir`" --user-data-dir `"$($vsPaths.UserDataDir)`" --extensions-dir `"$($vsPaths.ExtensionsDir)`" --locale zh-tw"
    Start-Process -FilePath "cmd.exe" -ArgumentList $argStr -WorkingDirectory $TargetWorkspaceDir -WindowStyle Hidden
}

# ==============================================================================
# Android 執行期環境服務
# ==============================================================================

function Sync-AndroidSandboxHome {
    param([string]$TargetRootDir)

    $hostUserProfile = [Environment]::GetFolderPath("UserProfile")
    if ([string]::IsNullOrWhiteSpace($hostUserProfile)) {
        return
    }

    $hostAndroidDir    = Join-Path $hostUserProfile ".android"
    $sandboxAndroidDir = Join-Path $TargetRootDir "data\.android"

    if (-not (Test-Path -LiteralPath $sandboxAndroidDir)) {
        New-Item -ItemType Directory -Path $sandboxAndroidDir -Force | Out-Null
    }

    $resolvedSandbox = [System.IO.Path]::GetFullPath($sandboxAndroidDir).TrimEnd('\')
    $driveRoot       = [System.IO.Path]::GetPathRoot($resolvedSandbox)
    $isNtfs          = $false
    try { $isNtfs = ([System.IO.DriveInfo]::new($driveRoot).DriveFormat -eq "NTFS") } catch {}

    $hostExists     = Test-Path -LiteralPath $hostAndroidDir
    $isMatch        = $false

    if ($hostExists) {
        $item = Get-Item -LiteralPath $hostAndroidDir -Force
        if ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) {
            foreach ($t in @($item.Target)) {
                if (-not [string]::IsNullOrWhiteSpace($t)) {
                    $normTarget = ($t -replace '^\\\?\\', '').TrimEnd('\')
                    if ($normTarget -ieq $resolvedSandbox) {
                        $isMatch = $true
                        break
                    }
                }
            }
        }
    }

    # 1. 若已是正確指向沙盒的目錄聯接，直接結束
    if ($isMatch) {
        return
    }

    # 2. 若目標磁碟為 NTFS 且宿主機 .android 尚不存在，建立安全目錄聯接
    if ($isNtfs -and -not $hostExists) {
        cmd /c mklink /J "`"$hostAndroidDir`"" "`"$sandboxAndroidDir`"" 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $hostAndroidDir)) {
            return
        }
    }

    # 3. 宿主機 .android 已是真實資料夾、無效聯接或目標磁碟非 NTFS：絕不刪除宿主機檔案，僅執行 ADB 金鑰雙向補齊
    if (-not $hostExists) {
        New-Item -ItemType Directory -Path $hostAndroidDir -Force | Out-Null
    }

    $hostKey       = Join-Path $hostAndroidDir "adbkey"
    $hostKeyPub    = Join-Path $hostAndroidDir "adbkey.pub"
    $sandboxKey    = Join-Path $sandboxAndroidDir "adbkey"
    $sandboxKeyPub = Join-Path $sandboxAndroidDir "adbkey.pub"

    if (Test-Path -LiteralPath $hostKey) {
        # 宿主機已有金鑰：若隨身碟尚未備份則複製備份（若兩邊皆有則保留宿主機金鑰不覆蓋）
        if (-not (Test-Path -LiteralPath $sandboxKey)) {
            Copy-Item -LiteralPath $hostKey -Destination $sandboxKey -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $hostKeyPub) {
                Copy-Item -LiteralPath $hostKeyPub -Destination $sandboxKeyPub -Force -ErrorAction SilentlyContinue
            }
        }
    } elseif (Test-Path -LiteralPath $sandboxKey) {
        # 宿主機沒有金鑰，但隨身碟沙盒內有：補齊複製到宿主機
        Copy-Item -LiteralPath $sandboxKey -Destination $hostKey -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $sandboxKeyPub) {
            Copy-Item -LiteralPath $sandboxKeyPub -Destination $hostKeyPub -Force -ErrorAction SilentlyContinue
        }
    }
}

# ==============================================================================
# 服務路由分派器
# ==============================================================================

switch ($Target) {
    "vscode" {
        switch ($Action) {
            "init" {
                return (Initialize-VSCodeDataDirs -TargetRootDir $RootDir)
            }
            "launch" {
                Start-VSCodeRuntime -TargetRootDir $RootDir -TargetWorkspaceDir $WorkspaceDir
            }
            default {
                throw "Target 'vscode' 不支援 Action '$Action'（僅支援 init, launch）"
            }
        }
    }
    "android" {
        switch ($Action) {
            "sync" {
                Sync-AndroidSandboxHome -TargetRootDir $RootDir
            }
            default {
                throw "Target 'android' 不支援 Action '$Action'（僅支援 sync）"
            }
        }
    }
}

