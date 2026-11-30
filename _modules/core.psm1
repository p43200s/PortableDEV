$global:ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13

# 模組首次載入時記錄宿主機原始環境變數快照，供切換環境時還原使用
if (-not $script:BaseEnvSnapshot) {
    $script:BaseEnvSnapshot = @{}
    foreach ($entry in [Environment]::GetEnvironmentVariables("Process").GetEnumerator()) {
        $script:BaseEnvSnapshot[$entry.Key] = $entry.Value
    }
}

function Restore-BaseEnvironment {
    if (-not $script:BaseEnvSnapshot) { return }
    $currentVars = [Environment]::GetEnvironmentVariables("Process")
    foreach ($key in @($currentVars.Keys)) {
        if (-not $script:BaseEnvSnapshot.ContainsKey($key)) {
            [Environment]::SetEnvironmentVariable($key, $null, "Process")
        }
    }
    foreach ($key in $script:BaseEnvSnapshot.Keys) {
        [Environment]::SetEnvironmentVariable($key, $script:BaseEnvSnapshot[$key], "Process")
    }
}

function Get-AppConfig {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    if ($global:PortableAppConfig) {
        return $global:PortableAppConfig
    }
    $psdPath = Join-Path $RootDir "_modules\tools.psd1"
    if (Test-Path $psdPath) {
        $global:PortableAppConfig = Import-PowerShellDataFile $psdPath
        return $global:PortableAppConfig
    }
    throw "找不到設定檔: $psdPath"
}

function Get-AppVersion {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    return (Get-AppConfig -RootDir $RootDir).AppVer
}

function Get-ToolsConfig {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    return (Get-AppConfig -RootDir $RootDir).Tools
}

function Get-ToolMeta {
    param(
        [string]$RootDir,
        [string]$ToolKey
    )
    $toolsCfg = Get-ToolsConfig -RootDir $RootDir
    if (-not $toolsCfg.ContainsKey($ToolKey)) {
        throw "在 tools.psd1 中找不到工具定義: [$ToolKey]"
    }
    return $toolsCfg[$ToolKey]
}

# ==============================================================================
# 狀態管理機制 (data\state.json)
# ==============================================================================

function Get-ToolState {
    param([string]$RootDir)
    $stateFile = Join-Path $RootDir "data\state.json"
    $stateMap  = @{}

    if (Test-Path $stateFile) {
        try {
            $jsonObj = Get-Content -LiteralPath $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($jsonObj) {
                foreach ($prop in $jsonObj.PSObject.Properties) {
                    $stateMap[$prop.Name] = [bool]$prop.Value
                }
            }
        } catch {
            # 若 state.json 格式毀損則退回預設狀態，避免阻斷啟動
        }
    }
    return $stateMap
}

function Save-ToolState {
    param(
        [string]$RootDir,
        [hashtable]$StateMap
    )
    $dataDir = Join-Path $RootDir "data"
    if (-not (Test-Path $dataDir)) {
        New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    }
    $stateFile = Join-Path $dataDir "state.json"
    $ordered   = [ordered]@{}
    foreach ($k in ($StateMap.Keys | Sort-Object)) {
        $ordered[$k] = [bool]$StateMap[$k]
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    $jsonText  = if ($ordered.Count -gt 0) { ([PSCustomObject]$ordered | ConvertTo-Json -Depth 3) } else { "{}" }
    [System.IO.File]::WriteAllText($stateFile, $jsonText, $utf8NoBom)
}

function Set-ToolState {
    param(
        [string]$RootDir,
        [string]$ToolKey,
        [bool]$Enabled
    )
    $stateMap = Get-ToolState -RootDir $RootDir
    $stateMap[$ToolKey] = $Enabled
    Save-ToolState -RootDir $RootDir -StateMap $stateMap
}

function Test-ToolInstalled {
    param(
        [string]$RootDir,
        [string]$ToolKey
    )
    $meta      = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
    $targetDir = Join-Path $RootDir "apps\$($meta.Dir)"
    return ((Test-Path $targetDir) -and ($null -ne (Get-ChildItem -Path $targetDir -ErrorAction SilentlyContinue | Select-Object -First 1)))
}

function Test-ToolEnabled {
    param(
        [string]$RootDir,
        [string]$ToolKey,
        [hashtable]$StateCache = $null
    )
    if (-not (Test-ToolInstalled -RootDir $RootDir -ToolKey $ToolKey)) {
        return $false
    }
    $stateMap = if ($null -ne $StateCache) { $StateCache } else { Get-ToolState -RootDir $RootDir }
    if ($stateMap.ContainsKey($ToolKey)) {
        return [bool]$stateMap[$ToolKey]
    }
    # 已安裝但尚未寫入 state.json 的舊版升級工具，預設視為啟用
    return $true
}

function Get-ToolDependents {
    param(
        [string]$RootDir,
        [string]$TargetToolKey,
        [switch]$OnlyActive
    )
    $toolsCfg   = Get-ToolsConfig -RootDir $RootDir
    $stateCache = Get-ToolState -RootDir $RootDir
    $dependents = @()

    foreach ($key in $toolsCfg.Keys) {
        if ($key -eq $TargetToolKey) { continue }
        $meta = $toolsCfg[$key]
        if ($meta.DependsOn -and ($meta.DependsOn -contains $TargetToolKey)) {
            if ($OnlyActive) {
                if (Test-ToolEnabled -RootDir $RootDir -ToolKey $key -StateCache $stateCache) {
                    $dependents += $key
                }
            } else {
                $dependents += $key
            }
        }
    }
    return $dependents
}

# ==============================================================================
# 沙盒環境與目錄初始化
# ==============================================================================

function Set-SandboxEnvironment {
    param([string]$RootDir)
    $dataDir = Join-Path $RootDir "data"
    [Environment]::SetEnvironmentVariable("USERPROFILE",  $dataDir, "Process")
    [Environment]::SetEnvironmentVariable("HOME",         $dataDir, "Process")
    [Environment]::SetEnvironmentVariable("APPDATA",      (Join-Path $dataDir "AppData\Roaming"), "Process")
    [Environment]::SetEnvironmentVariable("LOCALAPPDATA", (Join-Path $dataDir "AppData\Local"), "Process")
}

function Initialize-PortableDirs {
    param([string]$RootDir)
    $dirs = @(
        "workspace", "data", "apps", "apps\_cache",
        "data\Desktop", "data\Downloads", "data\Documents", "data\Documents\WindowsPowerShell",
        "data\AppData\Roaming", "data\AppData\Local",
        "data\agy-home", "data\.npm-global", "data\.npm-cache",
        "data\.config", "data\.local\bin", "data\.uv", "data\.uv\python",
        "data\vscode\user-data\User", "data\vscode\extensions"
    )
    foreach ($d in $dirs) {
        $fullPath = Join-Path $RootDir $d
        if (-not (Test-Path $fullPath)) {
            New-Item -ItemType Directory -Path $fullPath -Force | Out-Null
        }
    }

    # 建立 AI Agent 共用金鑰設定檔範本（不覆蓋既有檔案）
    $envExample = Join-Path $RootDir "data\agent.env.example"
    if (-not (Test-Path $envExample)) {
        $sampleContent = @"
# 將此檔案複製為 agent.env 並填入 API 金鑰
# 啟動環境且掛載任一 AI Agent 工具時，系統將自動載入以下環境變數至當前終端機工作階段

# OPENAI_API_KEY=sk-...
# ANTHROPIC_API_KEY=sk-ant-...
# GEMINI_API_KEY=AIza...
"@
        $utf8NoBom = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllText($envExample, $sampleContent, $utf8NoBom)
    }
}

function Import-AgentEnvFile {
    param([string]$RootDir)
    $envFile = Join-Path $RootDir "data\agent.env"
    if (-not (Test-Path $envFile)) { return }

    foreach ($line in (Get-Content -LiteralPath $envFile -Encoding UTF8)) {
        $trimmed = $line.Trim()
        if ([string]::IsNullOrEmpty($trimmed) -or $trimmed.StartsWith("#")) { continue }
        if ($trimmed -match '^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
            $k = $Matches[1]
            $v = $Matches[2].Trim().Trim('"').Trim("'")
            if (-not [string]::IsNullOrEmpty($v)) {
                [Environment]::SetEnvironmentVariable($k, $v, "Process")
            }
        }
    }
}

function Get-UvPythonExe {
    param([string]$RootDir)
    $uvPyRoot = Join-Path $RootDir "data\.uv\python"
    if (-not (Test-Path $uvPyRoot)) { return $null }
    return Get-ChildItem -Path $uvPyRoot -Filter "python.exe" -Recurse -Depth 2 -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending |
        Select-Object -First 1
}

function Initialize-VSCodeConfig {
    param([string]$RootDir)
    $vsDataDir     = Join-Path $RootDir "data\vscode"
    $vsUserDataDir = Join-Path $vsDataDir "user-data"
    $vsExtDir      = Join-Path $vsDataDir "extensions"
    $userConfigDir = Join-Path $vsUserDataDir "User"

    foreach ($d in @($vsDataDir, $vsUserDataDir, $vsExtDir, $userConfigDir)) {
        if (-not (Test-Path $d)) {
            New-Item -ItemType Directory -Path $d -Force | Out-Null
        }
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    $argvFile  = Join-Path $userConfigDir "argv.json"
    if (-not (Test-Path $argvFile)) {
        $defaultArgv = @"
{
    "enable-crash-reporter": false,
    "locale": "zh-tw"
}
"@
        [System.IO.File]::WriteAllText($argvFile, $defaultArgv, $utf8NoBom)
    }

    return @{
        DataDir       = $vsDataDir
        UserDataDir   = $vsUserDataDir
        ExtensionsDir = $vsExtDir
        UserConfigDir = $userConfigDir
    }
}

function Get-CachedPackage {
    param(
        [string]$RootDir,
        [string]$Url,
        [string]$FileName,
        [string]$DisplayName
    )
    $cacheDir = Join-Path $RootDir "apps\_cache"
    if (-not (Test-Path $cacheDir)) {
        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
    }

    $pkgFile = Join-Path $cacheDir $FileName
    $tmpFile = "$pkgFile.tmp"

    if ((Test-Path $pkgFile) -and ((Get-Item $pkgFile).Length -gt 0)) {
        Write-Status -Level "CACHE" -Message "找到本地快取 ($FileName)，跳過下載！"
        return $pkgFile
    }

    if ((Test-Path $tmpFile) -and ((Get-Item $tmpFile).Length -gt 0)) {
        $resumeMB = [Math]::Round((Get-Item $tmpFile).Length / 1MB, 2)
        Write-Status -Level "INFO" -Message "偵測到未完成暫存檔 ($resumeMB MB)，接續下載 $DisplayName..."
    } else {
        Write-Status -Level "INFO" -Message "正在下載 $DisplayName..."
    }

    & curl.exe -L -f -C - --progress-bar "$Url" -o "$tmpFile"
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $tmpFile) -or ((Get-Item $tmpFile).Length -eq 0)) {
        throw "下載 $DisplayName 失敗或中斷（暫存檔已保留，下次執行可接續下載）。"
    }

    if (Test-Path $pkgFile) { Remove-Item $pkgFile -Force -ErrorAction SilentlyContinue }
    Move-Item -Path $tmpFile -Destination $pkgFile -Force
    return $pkgFile
}

function Clear-ToolDirectory {
    param([string]$TargetDir)
    if (-not (Test-Path $TargetDir)) { return }

    $item = Get-Item -LiteralPath $TargetDir -Force
    if ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) {
        cmd /c rmdir "`"$TargetDir`"" 2>$null
        return
    }

    try {
        cmd /c "attrib -r -s -h `"$TargetDir\*`" /s /d" 2>$null
        Remove-Item -Path $TargetDir -Recurse -Force -ErrorAction Stop
    } catch {
        throw "無法清除目標資料夾 [$TargetDir]，請確認該工具的相關視窗或背景程式已完全關閉後再試。"
    }
}

function Get-7ZipPath {
    param([string]$RootDir)
    $cacheDir = Join-Path $RootDir "apps\_cache"
    if (-not (Test-Path $cacheDir)) {
        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
    }
    $exe = Join-Path $cacheDir "7zr.exe"
    if (-not (Test-Path $exe) -or ((Get-Item $exe).Length -eq 0)) {
        $tmpExe = "$exe.tmp"
        Write-Status -Level "INFO" -Message "正在下載解壓縮工具 7zr.exe..."
        & curl.exe -L -f -C - --progress-bar "https://www.7-zip.org/a/7zr.exe" -o "$tmpExe"
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $tmpExe) -or ((Get-Item $tmpExe).Length -eq 0)) {
            throw "下載 7zr.exe 失敗。"
        }
        if (Test-Path $exe) { Remove-Item $exe -Force -ErrorAction SilentlyContinue }
        Move-Item -Path $tmpExe -Destination $exe -Force
    }
    return $exe
}

function Complete-ToolInstall {
    param(
        [string]$RootDir,
        [string]$DirName,
        [string]$Version
    )
    $targetDir = Join-Path $RootDir "apps\$DirName"
    Set-Content -Path (Join-Path $targetDir "version.txt") -Value $Version -Encoding ASCII

    # 自動將對應工具在 state.json 標記為啟用
    $toolsCfg = Get-ToolsConfig -RootDir $RootDir
    foreach ($k in $toolsCfg.Keys) {
        if ($toolsCfg[$k].Dir -eq $DirName) {
            Set-ToolState -RootDir $RootDir -ToolKey $k -Enabled $true
            break
        }
    }

    Write-Status -Level "OK" -Message "$DirName ($Version) 安裝完成！"
}

# 保留供個別安裝腳本（如 android.ps1 需要確保 jdk17 就緒）內部呼叫
function Confirm-ToolReady {
    param(
        [string]$RootDir,
        [string]$ToolKey,
        [hashtable]$ToolMeta
    )
    if (Test-ToolInstalled -RootDir $RootDir -ToolKey $ToolKey) {
        return $true
    }

    Write-Status -Level "WARN" -Message "相依套件 $($ToolMeta.Name) 尚未安裝，正在自動補齊..."
    $scriptName = if ($ToolMeta.Installer) { $ToolMeta.Installer } else { $ToolKey }
    $memFunc    = "Invoke-Installer_$scriptName"
    $installer  = Join-Path $RootDir "_modules\installers\$scriptName.ps1"

    if (Get-Command $memFunc -ErrorAction SilentlyContinue) {
        & $memFunc -RootDir $RootDir -ToolKey $ToolKey -Mode "install"
        return (Test-ToolInstalled -RootDir $RootDir -ToolKey $ToolKey)
    } elseif (Test-Path $installer) {
        & $installer -RootDir $RootDir -ToolKey $ToolKey -Mode "install"
        return (Test-ToolInstalled -RootDir $RootDir -ToolKey $ToolKey)
    } else {
        Write-Status -Level "ERR" -Message "找不到安裝腳本或內建模組: $scriptName"
        return $false
    }
}

# ==============================================================================
# 狀態驅動環境掛載 (Opt-in & State-Driven)
# ==============================================================================

function Mount-PortableProfile {
    param(
        [string]$RootDir,
        [string[]]$ToolKeys,
        [string[]]$RequiredTools = @()
    )
    Restore-BaseEnvironment

    $toolsCfg   = Get-ToolsConfig -RootDir $RootDir
    $stateCache = Get-ToolState -RootDir $RootDir
    $wsDir      = Join-Path $RootDir "workspace"
    $dataDir    = Join-Path $RootDir "data"

    # 1. 檢查核心必要工具是否已安裝且已啟用（例如進入 VS Code 必須有 vscode；Android 必須有 android 與 jdk17）
    $missingRequired = @()
    foreach ($reqKey in $RequiredTools) {
        if (-not (Test-ToolEnabled -RootDir $RootDir -ToolKey $reqKey -StateCache $stateCache)) {
            $reqName = if ($toolsCfg.ContainsKey($reqKey)) { $toolsCfg[$reqKey].Name } else { $reqKey }
            $statusHint = if (Test-ToolInstalled -RootDir $RootDir -ToolKey $reqKey) { "已停用" } else { "未安裝" }
            $missingRequired += "$reqName ($statusHint)"
        }
    }
    if ($missingRequired.Count -gt 0) {
        throw "啟動失敗，必要工具尚未就緒：$($missingRequired -join '、')。請先前往 [U] 工具管理中心 安裝或啟用。"
    }

    Set-SandboxEnvironment -RootDir $RootDir

    $addedPaths   = @()
    $mountedTools = @()
    $hasAgent     = $false

    # 2. 僅掛載「已安裝 且 已啟用」的工具，靜默跳過未安裝或停用項目
    foreach ($key in $ToolKeys) {
        if (-not $toolsCfg.ContainsKey($key)) { continue }
        if (-not (Test-ToolEnabled -RootDir $RootDir -ToolKey $key -StateCache $stateCache)) {
            continue
        }

        $meta   = $toolsCfg[$key]
        $appDir = Join-Path $RootDir "apps\$($meta.Dir)"

        foreach ($rel in $meta.Paths) {
            if ($rel -like "{DATA}*") {
                $addedPaths += $rel.Replace("{DATA}", $dataDir)
            } elseif ($rel -like "{WORKSPACE}*") {
                $addedPaths += $rel.Replace("{WORKSPACE}", $wsDir)
            } elseif ([string]::IsNullOrEmpty($rel)) {
                $addedPaths += $appDir
            } else {
                $addedPaths += (Join-Path $appDir $rel)
            }
        }

        if ($meta.Env) {
            foreach ($envKey in $meta.Env.Keys) {
                $val = $meta.Env[$envKey].Replace("{APP}", $appDir).Replace("{WORKSPACE}", $wsDir).Replace("{DATA}", $dataDir)
                [Environment]::SetEnvironmentVariable($envKey, $val, "Process")
            }
        }

        if ($meta.Category -eq "Agent") {
            $hasAgent = $true
        }
        $mountedTools += $key
    }

    if ($addedPaths.Count -gt 0) {
        $env:PATH = ($addedPaths -join ";") + ";" + $env:PATH
    }

    # 3. 若本次有掛載任何 AI Agent，自動注入 data\agent.env 內的共用 API 金鑰
    if ($hasAgent) {
        Import-AgentEnvFile -RootDir $RootDir
    }

    return $mountedTools
}

function Test-PortableEnvironment {
    param(
        [string]$RootDir,
        [string[]]$MountedToolKeys
    )
    $div = Get-LineDivider
    Write-Host "`n$div" -ForegroundColor DarkCyan
    Write-Host " 環境自我檢測報告（僅檢測已啟用掛載項目）" -ForegroundColor Cyan
    Write-Host $div -ForegroundColor DarkCyan

    $toolsCfg = Get-ToolsConfig -RootDir $RootDir
    $hasError = $false

    if (-not $MountedToolKeys -or $MountedToolKeys.Count -eq 0) {
        Write-Host "  [INFO] 目前未啟用任何可攜式工具，已進入純淨沙盒終端機。" -ForegroundColor Yellow
    } else {
        foreach ($key in $MountedToolKeys) {
            $meta = $toolsCfg[$key]
            if (-not $meta -or -not $meta.VerifyCmd) { continue }

            $parts   = $meta.VerifyCmd -split '\s+', 2
            $cmdName = $parts[0]
            $cmdArgs = if ($parts.Count -gt 1) { $parts[1] } else { "" }

            $cmdInfo = Get-Command $cmdName -ErrorAction SilentlyContinue
            if ($cmdInfo -and ($cmdInfo.Source -like "*$RootDir*")) {
                $rawOut = cmd /c "`"$($cmdInfo.Source)`" $cmdArgs 2>&1"
                $lines  = @($rawOut | Where-Object { $_ -and $_.ToString().Trim() -ne "" })
                $verOut = if ($key -eq "android") {
                    ($lines | Select-Object -Last 1).ToString().Trim()
                } else {
                    ($lines | Select-Object -First 1).ToString().Trim()
                }
                Write-Host ("  [OK] {0,-10} -> {1}" -f $key.ToUpper(), $verOut) -ForegroundColor Green
            } else {
                $actual = if ($cmdInfo) { $cmdInfo.Source } else { "找不到執行檔" }
                Write-Host ("  [FAIL] {0,-8} -> 路徑異常 ($actual)" -f $key.ToUpper()) -ForegroundColor Red
                $hasError = $true
            }
        }
    }

    Write-Host $div -ForegroundColor DarkGray
    Write-Host "  沙盒家目錄    : $env:USERPROFILE" -ForegroundColor Gray
    if ($env:NPM_CONFIG_PREFIX) {
        Write-Host "  NPM 全域目錄  : $env:NPM_CONFIG_PREFIX" -ForegroundColor Gray
    }
    if ($env:UV_PYTHON_INSTALL_DIR) {
        Write-Host "  UV Python目錄 : $env:UV_PYTHON_INSTALL_DIR" -ForegroundColor Gray
    }
    if ($env:GEMINI_CLI_HOME) {
        Write-Host "  Agy 設定目錄  : $env:GEMINI_CLI_HOME" -ForegroundColor Gray
    }
    Write-Host "$div`n" -ForegroundColor DarkCyan

    if ($hasError) {
        Write-Status -Level "WARN" -Message "偵測到部分工具路徑異常，請檢查上方 [FAIL] 訊息。"
        Wait-UserPause -Message "<< 按 Enter 鍵繼續啟動（或按 Ctrl+C 中止） >>"
    }
}

function Get-GitHubLatestTag {
    param([string]$Repo)
    $latestUrl = "https://github.com/$Repo/releases/latest"
    $effectiveUrl = & curl.exe -sIL -o NUL -w "%{url_effective}" "$latestUrl"
    if ($LASTEXITCODE -eq 0 -and $effectiveUrl -match '/releases/tag/([^/\s]+)$') {
        return $Matches[1]
    }
    throw "無法從 GitHub 取得 $Repo 最新版本資訊"
}

Export-ModuleMember -Function Restore-BaseEnvironment, Get-AppConfig, Get-AppVersion, Get-ToolsConfig, Get-ToolMeta, Get-ToolState, Save-ToolState, Set-ToolState, Test-ToolInstalled, Test-ToolEnabled, Get-ToolDependents, Set-SandboxEnvironment, Initialize-PortableDirs, Import-AgentEnvFile, Get-UvPythonExe, Initialize-VSCodeConfig, Get-CachedPackage, Clear-ToolDirectory, Get-7ZipPath, Complete-ToolInstall, Confirm-ToolReady, Mount-PortableProfile, Test-PortableEnvironment, Get-GitHubLatestTag