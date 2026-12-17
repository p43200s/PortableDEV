# ==============================================================================
# sys_core.psm1 - 統一系統核心引擎（環境沙盒、JSON 持久化、下載解壓與宣告式安裝）
# ==============================================================================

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

function Get-SystemArch {
    $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    if ($arch -eq "ARM64") { return "arm64" }
    return "x64"
}

function Get-AppConfig {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    if ($global:PortableAppConfig) {
        return $global:PortableAppConfig
    }
    $psdPath = Join-Path $RootDir "_src\sys_config.psd1"
    if (Test-Path -LiteralPath $psdPath) {
        $global:PortableAppConfig = Import-PowerShellDataFile -LiteralPath $psdPath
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
        throw "在 sys_config.psd1 中找不到工具定義: [$ToolKey]"
    }
    return $toolsCfg[$ToolKey]
}

# ==============================================================================
# 全域統一 JSON 持久化原語
# ==============================================================================

function Read-JsonData {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )
    $map = @{}
    if (Test-Path -LiteralPath $Path) {
        try {
            $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $obj = $raw | ConvertFrom-Json
                if ($null -ne $obj) {
                    foreach ($prop in $obj.PSObject.Properties) {
                        $map[$prop.Name] = $prop.Value
                    }
                }
            }
        } catch {
            # 若 JSON 檔案損毀或格式異常，容錯回傳空雜湊表
        }
    }
    return $map
}

function Write-JsonData {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [hashtable]$Data,

        [int]$Depth = 4
    )
    $parentDir = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($parentDir) -and -not (Test-Path -LiteralPath $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    $ordered = [ordered]@{}
    foreach ($k in ($Data.Keys | Sort-Object)) {
        $ordered[$k] = $Data[$k]
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    $jsonText  = if ($ordered.Count -gt 0) {
        ([PSCustomObject]$ordered | ConvertTo-Json -Depth $Depth)
    } else {
        "{}"
    }
    [System.IO.File]::WriteAllText($Path, $jsonText, $utf8NoBom)
}

# ==============================================================================
# 狀態與已安裝清單管理 (data\state.json & apps\installed.json)
# ==============================================================================

function Get-ToolState {
    param([string]$RootDir)
    $stateFile = Join-Path $RootDir "data\state.json"
    $rawMap    = Read-JsonData -Path $stateFile
    $stateMap  = @{}
    foreach ($k in $rawMap.Keys) {
        $stateMap[$k] = [bool]$rawMap[$k]
    }
    return $stateMap
}

function Save-ToolState {
    param(
        [string]$RootDir,
        [hashtable]$StateMap
    )
    $stateFile = Join-Path $RootDir "data\state.json"
    $cleanMap  = @{}
    foreach ($k in $StateMap.Keys) {
        $cleanMap[$k] = [bool]$StateMap[$k]
    }
    Write-JsonData -Path $stateFile -Data $cleanMap -Depth 3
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

function Get-InstalledManifest {
    param([string]$RootDir)
    $manifestFile = Join-Path $RootDir "apps\installed.json"
    return (Read-JsonData -Path $manifestFile)
}

function Get-InstalledToolVersion {
    param(
        [string]$RootDir,
        [string]$ToolKey,
        [hashtable]$ManifestCache = $null
    )
    $manifest = if ($null -ne $ManifestCache) { $ManifestCache } else { Get-InstalledManifest -RootDir $RootDir }
    if ($manifest.ContainsKey($ToolKey)) {
        $entry = $manifest[$ToolKey]
        if ($null -ne $entry -and -not [string]::IsNullOrWhiteSpace([string]$entry.Version)) {
            return [string]$entry.Version
        }
    }
    return $null
}

function Get-InstalledToolVariant {
    param(
        [string]$RootDir,
        [string]$ToolKey,
        [hashtable]$ManifestCache = $null
    )
    $manifest = if ($null -ne $ManifestCache) { $ManifestCache } else { Get-InstalledManifest -RootDir $RootDir }
    if ($manifest.ContainsKey($ToolKey)) {
        $entry = $manifest[$ToolKey]
        if ($null -ne $entry -and $null -ne $entry.PSObject.Properties["Variant"] -and -not [string]::IsNullOrWhiteSpace([string]$entry.Variant)) {
            return [string]$entry.Variant
        }
    }
    return $null
}

function Test-ToolInstalled {
    param(
        [string]$RootDir,
        [string]$ToolKey,
        [hashtable]$ManifestCache = $null
    )
    $meta      = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
    $targetDir = Join-Path $RootDir "apps\$($meta.Dir)"
    $hasFiles  = (Test-Path -LiteralPath $targetDir) -and ($null -ne (Get-ChildItem -LiteralPath $targetDir -Force -ErrorAction SilentlyContinue | Select-Object -First 1))
    if (-not $hasFiles) {
        return $false
    }

    $manifest = if ($null -ne $ManifestCache) { $ManifestCache } else { Get-InstalledManifest -RootDir $RootDir }
    return $manifest.ContainsKey($ToolKey)
}

function Test-ToolEnabled {
    param(
        [string]$RootDir,
        [string]$ToolKey,
        [hashtable]$StateCache = $null,
        [hashtable]$ManifestCache = $null
    )
    if (-not (Test-ToolInstalled -RootDir $RootDir -ToolKey $ToolKey -ManifestCache $ManifestCache)) {
        return $false
    }
    $stateMap = if ($null -ne $StateCache) { $StateCache } else { Get-ToolState -RootDir $RootDir }
    if ($stateMap.ContainsKey($ToolKey)) {
        return [bool]$stateMap[$ToolKey]
    }
    return $false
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

    # 主機設定檔路徑（由權杖取得，不受下方改寫影響）：供需要以主機身分開啟瀏覽器的程式暫時還原（如 GCM 登入）
    $hostProfile = [Environment]::GetFolderPath("UserProfile")
    if ($hostProfile -and -not $hostProfile.StartsWith($dataDir, [StringComparison]::OrdinalIgnoreCase)) {
        [Environment]::SetEnvironmentVariable("PORTABLE_HOST_USERPROFILE",  $hostProfile, "Process")
        [Environment]::SetEnvironmentVariable("PORTABLE_HOST_APPDATA",      (Join-Path $hostProfile "AppData\Roaming"), "Process")
        [Environment]::SetEnvironmentVariable("PORTABLE_HOST_LOCALAPPDATA", (Join-Path $hostProfile "AppData\Local"), "Process")
    }
    # 瀏覽器（Chrome / Edge）依 USERPROFILE / LOCALAPPDATA 決定使用者設定檔；沙盒值會另開一個空白設定檔的瀏覽器。
    # explorer.exe 會把開啟動作轉交給主機的桌面程序執行（使用主機環境），因此支援 BROWSER 的工具改由它開啟網址
    [Environment]::SetEnvironmentVariable("BROWSER", (Join-Path $env:SystemRoot "explorer.exe"), "Process")

    [Environment]::SetEnvironmentVariable("USERPROFILE",  $dataDir, "Process")
    [Environment]::SetEnvironmentVariable("HOME",         $dataDir, "Process")
    [Environment]::SetEnvironmentVariable("APPDATA",      (Join-Path $dataDir "AppData\Roaming"), "Process")
    [Environment]::SetEnvironmentVariable("LOCALAPPDATA", (Join-Path $dataDir "AppData\Local"), "Process")

    # 舊式工具以 HOMEDRIVE + HOMEPATH 組合家目錄
    $drive = [System.IO.Path]::GetPathRoot($dataDir).TrimEnd('\')
    [Environment]::SetEnvironmentVariable("HOMEDRIVE", $drive, "Process")
    [Environment]::SetEnvironmentVariable("HOMEPATH",  $dataDir.Substring($drive.Length), "Process")

    # 暫存目錄導向沙盒（npm / uv / Claude / Add-Type 編譯暫存檔不再留在主機 %TEMP%）
    $tempDir = Join-Path $dataDir "Temp"
    [Environment]::SetEnvironmentVariable("TEMP", $tempDir, "Process")
    [Environment]::SetEnvironmentVariable("TMP",  $tempDir, "Process")

    # XDG 基礎目錄（OpenCode 等跨平台工具的設定 / 快取 / 資料 / 狀態）
    [Environment]::SetEnvironmentVariable("XDG_CONFIG_HOME", (Join-Path $dataDir ".config"), "Process")
    [Environment]::SetEnvironmentVariable("XDG_CACHE_HOME",  (Join-Path $dataDir ".cache"), "Process")
    [Environment]::SetEnvironmentVariable("XDG_DATA_HOME",   (Join-Path $dataDir ".local\share"), "Process")
    [Environment]::SetEnvironmentVariable("XDG_STATE_HOME",  (Join-Path $dataDir ".local\state"), "Process")

    # NVIDIA CUDA JIT 核心快取（預設寫入主機 %APPDATA%\NVIDIA\ComputeCache）
    [Environment]::SetEnvironmentVariable("CUDA_CACHE_PATH", (Join-Path $dataDir ".cache\nv"), "Process")

    # 使用者層級 PowerShell 模組路徑改指向沙盒（移除主機「文件\WindowsPowerShell\Modules」）
    $sandboxModules = Join-Path $dataDir "Documents\WindowsPowerShell\Modules"
    $modPaths = @(([string]$env:PSModulePath -split ';') | Where-Object {
        $_ -and -not ($_ -match '\\Documents\\(Windows)?PowerShell\\Modules\\?$' -and -not $_.StartsWith($dataDir, [StringComparison]::OrdinalIgnoreCase))
    })
    [Environment]::SetEnvironmentVariable("PSModulePath", ((@($sandboxModules) + $modPaths | Select-Object -Unique) -join ';'), "Process")
}

function Initialize-PortableDirs {
    param([string]$RootDir)
    $dirs = @(
        "workspace", "data", "apps", "apps\_cache",
        "data\Desktop", "data\Downloads", "data\Documents", "data\Documents\WindowsPowerShell\Modules",
        "data\AppData\Roaming", "data\AppData\Local",
        "data\agy-home", "data\.npm-global", "data\.npm-cache",
        "data\.config", "data\.local\bin", "data\.uv", "data\.uv\python",
        "data\vscode\user-data\User", "data\vscode\extensions",
        "data\.config\opencode", "data\.claude", "data\.codex", "data\.gradle", "data\logs",
        "data\Temp", "data\.cache", "data\.cache\nv", "data\.local\share", "data\.local\state", "data\.gcm",
        "Models"
    )
    foreach ($d in $dirs) {
        $fullPath = Join-Path $RootDir $d
        if (-not (Test-Path -LiteralPath $fullPath)) {
            New-Item -ItemType Directory -Path $fullPath -Force | Out-Null
        }
    }

    # 沙盒暫存目錄：每次啟動清除超過 7 天的項目（使用中被鎖定的檔案略過）
    $tempDir = Join-Path $RootDir "data\Temp"
    $cutoff  = (Get-Date).AddDays(-7)
    foreach ($item in @(Get-ChildItem -LiteralPath $tempDir -Force -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $cutoff })) {
        try { Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop } catch {}
    }

    $ocAgentsFile = Join-Path $RootDir "data\.config\opencode\AGENTS.md"
    if (-not (Test-Path -LiteralPath $ocAgentsFile)) {
        $agentsContent = @"
# Global Rules
- Always respond and explain in Traditional Chinese (繁體中文).
- Keep code syntax, identifiers, and technical terms accurate.
"@
        $utf8NoBom = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllText($ocAgentsFile, $agentsContent, $utf8NoBom)
    }

    # 建立 AI Agent 共用金鑰設定檔範本（不覆蓋既有檔案）
    $envExample = Join-Path $RootDir "data\agent.env.example"
    if (-not (Test-Path -LiteralPath $envExample)) {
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
    if (-not (Test-Path -LiteralPath $envFile)) { return }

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
    if (-not (Test-Path -LiteralPath $uvPyRoot)) { return $null }
    return Get-ChildItem -Path $uvPyRoot -Filter "python.exe" -Recurse -Depth 2 -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending |
        Select-Object -First 1
}

# ==============================================================================
# 通用斷點續傳下載引擎
# ==============================================================================

function Invoke-ResumableDownload {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$Url,

        [Parameter(Mandatory)]
        [string]$DestinationDir,

        [Parameter(Mandatory)]
        [string]$FileName,

        [string]$DisplayName = "",

        [switch]$KeepInCache
    )

    if ([string]::IsNullOrWhiteSpace($DisplayName)) {
        $DisplayName = $FileName
    }

    $cacheDir  = Join-Path $DestinationDir "_cache"
    $finalPath = if ($KeepInCache) {
        Join-Path $cacheDir $FileName
    } else {
        Join-Path $DestinationDir $FileName
    }

    if ($KeepInCache -and (Test-Path -LiteralPath $finalPath) -and ((Get-Item -LiteralPath $finalPath).Length -gt 0)) {
        Write-Status -Level "CACHE" -Message "找到本地快取 ($FileName)，跳過下載！"
        return $finalPath
    }

    if (-not (Test-Path -LiteralPath $cacheDir)) {
        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
    }
    if (-not $KeepInCache -and -not (Test-Path -LiteralPath $DestinationDir)) {
        New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
    }

    $tmpFile = Join-Path $cacheDir "$FileName.tmp"

    if ((Test-Path -LiteralPath $tmpFile) -and ((Get-Item -LiteralPath $tmpFile).Length -gt 0)) {
        $resumeMB = [Math]::Round((Get-Item -LiteralPath $tmpFile).Length / 1MB, 2)
        Write-Status -Level "INFO" -Message "偵測到未完成暫存檔 ($resumeMB MB)，接續下載 $DisplayName..."
    } else {
        Write-Status -Level "INFO" -Message "正在下載 $DisplayName..."
    }

    & curl.exe -L -f -C - --progress-bar "$Url" -o "$tmpFile"
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $tmpFile) -or ((Get-Item -LiteralPath $tmpFile).Length -eq 0)) {
        throw "下載 $DisplayName 失敗或中斷（暫存檔已保留於 $tmpFile，下次執行可接續下載）。"
    }

    if (Test-Path -LiteralPath $finalPath) {
        Remove-Item -LiteralPath $finalPath -Force -ErrorAction SilentlyContinue
    }
    Move-Item -LiteralPath $tmpFile -Destination $finalPath -Force

    if (-not $KeepInCache -and (Test-Path -LiteralPath $cacheDir)) {
        $remaining = Get-ChildItem -LiteralPath $cacheDir -Force -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -eq $remaining) {
            Remove-Item -LiteralPath $cacheDir -Force -ErrorAction SilentlyContinue
        }
    }

    return $finalPath
}

function Get-Portable7Zip {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )

    if ([string]::IsNullOrWhiteSpace($RootDir)) {
        $RootDir = Split-Path -Parent $PSScriptRoot
    }

    $appsDir = Join-Path $RootDir "apps"
    return (Invoke-ResumableDownload `
        -Url "https://www.7-zip.org/a/7zr.exe" `
        -DestinationDir $appsDir `
        -FileName "7zr.exe" `
        -DisplayName "解壓縮工具 7zr.exe" `
        -KeepInCache)
}

# ==============================================================================
# 通用解壓縮、安全清理與標準安裝原語
# ==============================================================================

function Clear-ToolDirectory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$TargetDir
    )

    if (-not (Test-Path -LiteralPath $TargetDir)) { return }

    $item = Get-Item -LiteralPath $TargetDir -Force
    if ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) {
        cmd /c rmdir "`"$TargetDir`"" 2>$null
        return
    }

    try {
        cmd /c "attrib -r -s -h `"$TargetDir\*`" /s /d" 2>$null
        Remove-Item -LiteralPath $TargetDir -Recurse -Force -ErrorAction Stop
    } catch {
        throw "無法清除目標資料夾 [$TargetDir]，請確認該工具的相關視窗或背景程式已完全關閉後再試。"
    }
}

function Expand-PortableArchive {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ArchivePath,

        [Parameter(Mandatory)]
        [string]$DestinationDir,

        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )

    if (-not (Test-Path -LiteralPath $ArchivePath)) {
        throw "找不到指定的壓縮檔: $ArchivePath"
    }

    if (-not (Test-Path -LiteralPath $DestinationDir)) {
        New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
    }

    $lowerPath = $ArchivePath.ToLowerInvariant()
    if ($lowerPath.EndsWith(".zip")) {
        Expand-Archive -LiteralPath $ArchivePath -DestinationPath $DestinationDir -Force
    } elseif ($lowerPath.EndsWith(".7z") -or $lowerPath.EndsWith(".7z.exe")) {
        $sevenZip = Get-Portable7Zip -RootDir $RootDir
        & $sevenZip x "$ArchivePath" "-o$DestinationDir" -y | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "使用 7zr.exe 解壓縮 [$ArchivePath] 失敗 (結束代碼: $LASTEXITCODE)"
        }
    } else {
        throw "不支援的壓縮檔格式: $ArchivePath（僅支援 .zip、.7z 與 .7z.exe）"
    }
}

function Complete-ToolInstall {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RootDir,

        [Parameter(Mandatory)]
        [string]$ToolKey,

        [Parameter(Mandatory)]
        [string]$Version,

        # 選填：工具安裝變體（例如 llama.cpp 的 "cuda12" / "cuda13" / "vulkan"）
        [string]$Variant = ""
    )

    $meta = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
    $arch = Get-SystemArch

    $manifestPath = Join-Path $RootDir "apps\installed.json"
    $manifestMap  = Read-JsonData -Path $manifestPath
    $entry = [ordered]@{
        Version     = $Version
        Dir         = $meta.Dir
        Arch        = $arch
        InstalledAt = (Get-Date).ToString("o")
    }
    if (-not [string]::IsNullOrWhiteSpace($Variant)) {
        $entry["Variant"] = $Variant
    }
    $manifestMap[$ToolKey] = [PSCustomObject]$entry
    Write-JsonData -Path $manifestPath -Data $manifestMap -Depth 4

    Set-ToolState -RootDir $RootDir -ToolKey $ToolKey -Enabled $true
    $variantText = if (-not [string]::IsNullOrWhiteSpace($Variant)) { " [$Variant]" } else { "" }
    Write-Status -Level "OK" -Message "$($meta.Dir) ($Version)$variantText 安裝完成！"
}

function Remove-InstalledToolRecord {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RootDir,

        [Parameter(Mandatory)]
        [string]$ToolKey
    )

    $manifestPath = Join-Path $RootDir "apps\installed.json"
    if (-not (Test-Path -LiteralPath $manifestPath)) { return }

    $manifestMap = Read-JsonData -Path $manifestPath
    if ($manifestMap.ContainsKey($ToolKey)) {
        $manifestMap.Remove($ToolKey)
        Write-JsonData -Path $manifestPath -Data $manifestMap -Depth 4
    }
}

function Install-DirectCopyPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RootDir,

        [Parameter(Mandatory)]
        [string]$ToolKey,

        [Parameter(Mandatory)]
        [string]$DirName,

        [Parameter(Mandatory)]
        [string]$SourcePath,

        [Parameter(Mandatory)]
        [string]$TargetExeName,

        [Parameter(Mandatory)]
        [string]$Version
    )

    if (-not (Test-Path -LiteralPath $SourcePath)) {
        throw "找不到來源執行檔: $SourcePath"
    }

    $targetDir = Join-Path $RootDir "apps\$DirName"
    $destExe   = Join-Path $targetDir $TargetExeName

    Clear-ToolDirectory -TargetDir $targetDir
    New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    Copy-Item -LiteralPath $SourcePath -Destination $destExe -Force
    Unblock-File -LiteralPath $destExe -ErrorAction SilentlyContinue

    Complete-ToolInstall -RootDir $RootDir -ToolKey $ToolKey -Version $Version
}

function Install-SingleBinaryPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RootDir,

        [Parameter(Mandatory)]
        [string]$ToolKey,

        [Parameter(Mandatory)]
        [string]$DirName,

        [Parameter(Mandatory)]
        [string]$ArchivePath,

        [Parameter(Mandatory)]
        [string]$ExeFilter,

        [string]$TargetExeName = "",

        [Parameter(Mandatory)]
        [string]$Version
    )

    $targetDir = Join-Path $RootDir "apps\$DirName"
    $tmpDir    = Join-Path $RootDir "apps\_cache\tmp_${DirName}_$(Get-Random)"

    try {
        Expand-PortableArchive -ArchivePath $ArchivePath -DestinationDir $tmpDir -RootDir $RootDir
        $exeItems = @(Get-ChildItem -LiteralPath $tmpDir -Filter $ExeFilter -Recurse -File)
        if ($exeItems.Count -eq 0) {
            throw "在壓縮檔中找不到符合 [$ExeFilter] 的執行檔"
        }

        Clear-ToolDirectory -TargetDir $targetDir
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null

        if (-not [string]::IsNullOrWhiteSpace($TargetExeName)) {
            $destExe = Join-Path $targetDir $TargetExeName
            Move-Item -LiteralPath $exeItems[0].FullName -Destination $destExe -Force
            Unblock-File -LiteralPath $destExe -ErrorAction SilentlyContinue
        } else {
            foreach ($item in $exeItems) {
                $destExe = Join-Path $targetDir $item.Name
                Move-Item -LiteralPath $item.FullName -Destination $destExe -Force
                Unblock-File -LiteralPath $destExe -ErrorAction SilentlyContinue
            }
        }
    } finally {
        if (Test-Path -LiteralPath $tmpDir) {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Complete-ToolInstall -RootDir $RootDir -ToolKey $ToolKey -Version $Version
}

function Install-NestedDirPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RootDir,

        [Parameter(Mandatory)]
        [string]$ToolKey,

        [Parameter(Mandatory)]
        [string]$DirName,

        [Parameter(Mandatory)]
        [string]$ArchivePath,

        [string]$DirFilter = "*",

        [Parameter(Mandatory)]
        [string]$Version
    )

    $targetDir = Join-Path $RootDir "apps\$DirName"
    $tmpDir    = Join-Path $RootDir "apps\_cache\tmp_${DirName}_$(Get-Random)"

    try {
        Expand-PortableArchive -ArchivePath $ArchivePath -DestinationDir $tmpDir -RootDir $RootDir
        $innerDir = Get-ChildItem -LiteralPath $tmpDir -Directory -Filter $DirFilter | Select-Object -First 1
        if ($null -eq $innerDir) {
            throw "在壓縮檔中找不到符合 [$DirFilter] 的內層目錄"
        }

        Clear-ToolDirectory -TargetDir $targetDir
        Move-Item -LiteralPath $innerDir.FullName -Destination $targetDir -Force
    } finally {
        if (Test-Path -LiteralPath $tmpDir) {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Complete-ToolInstall -RootDir $RootDir -ToolKey $ToolKey -Version $Version
}

function Install-DirectArchivePackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RootDir,

        [Parameter(Mandatory)]
        [string]$ToolKey,

        [Parameter(Mandatory)]
        [string]$DirName,

        [Parameter(Mandatory)]
        [string]$ArchivePath,

        [Parameter(Mandatory)]
        [string]$Version,

        [switch]$SkipComplete
    )

    $targetDir = Join-Path $RootDir "apps\$DirName"
    Clear-ToolDirectory -TargetDir $targetDir

    Write-Status -Level "INFO" -Message "正在解壓縮 $DirName..."
    Expand-PortableArchive -ArchivePath $ArchivePath -DestinationDir $targetDir -RootDir $RootDir

    if (-not $SkipComplete) {
        Complete-ToolInstall -RootDir $RootDir -ToolKey $ToolKey -Version $Version
    }
}

# ==============================================================================
# 宣告式通用查詢與安裝調度器
# ==============================================================================

function Invoke-ToolInstaller {
    param(
        [string]$RootDir,
        [string]$ToolKey,
        [ValidateSet("query", "install")]
        [string]$Mode = "install"
    )
    $meta = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey

    # 分支 A：客製化腳本安裝器（git / uv / android / vscode）
    if (-not [string]::IsNullOrWhiteSpace([string]$meta.Installer)) {
        $scriptName = [string]$meta.Installer
        $memFunc    = "Invoke-App_$scriptName"

        if (Get-Command $memFunc -ErrorAction SilentlyContinue) {
            return (& $memFunc -RootDir $RootDir -ToolKey $ToolKey -Mode $Mode)
        }

        $installer = Join-Path $RootDir "_src\app_$scriptName.ps1"
        if (-not (Test-Path -LiteralPath $installer)) {
            throw "尚未實作安裝模組: app_$scriptName.ps1"
        }
        return (& $installer -RootDir $RootDir -ToolKey $ToolKey -Mode $Mode)
    }

    # 分支 B：宣告式通用查詢與安裝引擎（純資料驅動）
    if ([string]::IsNullOrWhiteSpace([string]$meta.SourceType)) {
        throw "工具 [$ToolKey] 缺少 Installer 或 SourceType 定義"
    }

    $sysArch = Get-SystemArch
    $ver     = ""
    $url     = ""

    switch ($meta.SourceType) {
        "AdoptiumApi" {
            $adoptArch = if ($sysArch -eq "arm64") { "aarch64" } else { "x64" }
            $apiUrl    = "https://api.adoptium.net/v3/assets/latest/$($meta.MajorVersion)/hotspot?architecture=$adoptArch&image_type=jdk&os=windows&vendor=eclipse"
            $api       = Invoke-RestMethod -Uri $apiUrl
            $ver       = [string]$api[0].version.semver
            $url       = [string]$api[0].binary.package.link
        }
        "NodeIndex" {
            $index = Invoke-RestMethod -Uri "https://nodejs.org/dist/index.json"
            $lts   = $index | Where-Object { $_.lts -ne $false } | Select-Object -First 1
            $ver   = ([string]$lts.version).TrimStart('v')
            $url   = "https://nodejs.org/dist/v$ver/node-v$ver-win-$sysArch.zip"
        }
        "JsonManifest" {
            $manifestUrl = [string]$meta.ManifestUrl
            if ($meta.PlatformMap -and $meta.PlatformMap.ContainsKey($sysArch)) {
                $manifestUrl = $manifestUrl.Replace("{PLATFORM}", [string]$meta.PlatformMap[$sysArch])
            }
            $manifestUrl = $manifestUrl.Replace("{ARCH}", $sysArch)
            $manifest    = Invoke-RestMethod -Uri $manifestUrl
            $ver         = [string]$manifest.version
            $url         = [string]$manifest.url
        }
        "GitHubTag" {
            $tag = Get-GitHubLatestTag -Repo ([string]$meta.Repo)
            $ver = if (-not [string]::IsNullOrWhiteSpace([string]$meta.TagStripRegex)) {
                $tag -replace [string]$meta.TagStripRegex, ''
            } else {
                $tag.TrimStart('v')
            }

            $assetName = ([string]$meta.AssetPattern).Replace("{ARCH}", $sysArch)
            if ($meta.TargetMap -and $meta.TargetMap.ContainsKey($sysArch)) {
                $assetName = $assetName.Replace("{TARGET}", [string]$meta.TargetMap[$sysArch])
            }
            $url = "https://github.com/$($meta.Repo)/releases/download/$tag/$assetName"
        }
        default {
            throw "不支援的宣告式來源類型: $($meta.SourceType)"
        }
    }

    if ($Mode -eq "query") {
        return @{ Version = $ver; Url = $url }
    }

    $safeVer = $ver -replace '[:+\\/\s]', '_'
    $cleanUrlPath = ($url -split '\?')[0].ToLowerInvariant()
    $ext = if ($cleanUrlPath.EndsWith(".7z.exe")) {
        ".7z.exe"
    } elseif ($cleanUrlPath.EndsWith(".exe")) {
        ".exe"
    } elseif ($cleanUrlPath.EndsWith(".7z")) {
        ".7z"
    } else {
        ".zip"
    }
    $cacheFileName = "$ToolKey-$safeVer-$sysArch$ext"

    $pkgFile = Invoke-ResumableDownload `
        -Url $url `
        -DestinationDir (Join-Path $RootDir "apps") `
        -FileName $cacheFileName `
        -DisplayName "$($meta.Name) $ver" `
        -KeepInCache

    switch ($meta.InstallType) {
        "DirectCopy" {
            Install-DirectCopyPackage `
                -RootDir $RootDir `
                -ToolKey $ToolKey `
                -DirName $meta.Dir `
                -SourcePath $pkgFile `
                -TargetExeName $meta.TargetExeName `
                -Version $ver
        }
        "SingleBinary" {
            $targetExe = if ($meta.TargetExeName) { [string]$meta.TargetExeName } else { "" }
            Install-SingleBinaryPackage `
                -RootDir $RootDir `
                -ToolKey $ToolKey `
                -DirName $meta.Dir `
                -ArchivePath $pkgFile `
                -ExeFilter $meta.ExeFilter `
                -TargetExeName $targetExe `
                -Version $ver
        }
        "NestedDir" {
            $dirFilter = if ($meta.DirFilter) { [string]$meta.DirFilter } else { "*" }
            Install-NestedDirPackage `
                -RootDir $RootDir `
                -ToolKey $ToolKey `
                -DirName $meta.Dir `
                -ArchivePath $pkgFile `
                -DirFilter $dirFilter `
                -Version $ver
        }
        default {
            throw "不支援的宣告式安裝類型: $($meta.InstallType)"
        }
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

    $missingRequired = @()
    foreach ($reqKey in $RequiredTools) {
        if (-not (Test-ToolEnabled -RootDir $RootDir -ToolKey $reqKey -StateCache $stateCache)) {
            $reqName    = if ($toolsCfg.ContainsKey($reqKey)) { $toolsCfg[$reqKey].Name } else { $reqKey }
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

    if ($hasAgent) {
        Import-AgentEnvFile -RootDir $RootDir
    }

    return $mountedTools
}

function Get-EnvironmentCheckReport {
    param(
        [string]$RootDir,
        [string[]]$MountedToolKeys
    )
    $toolsCfg = Get-ToolsConfig -RootDir $RootDir
    $items    = @()
    $hasError = $false

    if ($MountedToolKeys -and $MountedToolKeys.Count -gt 0) {
        foreach ($key in $MountedToolKeys) {
            $meta = $toolsCfg[$key]
            if (-not $meta -or -not $meta.VerifyCmd) { continue }

            $parts   = $meta.VerifyCmd -split '\s+', 2
            $cmdName = $parts[0]
            $cmdArgs = if ($parts.Count -gt 1) { $parts[1] } else { "" }

            $cmdInfo = Get-Command $cmdName -ErrorAction SilentlyContinue
            if ($cmdInfo -and ($cmdInfo.Source -like "*$RootDir*")) {
                $rawOut = cmd /c "`"$($cmdInfo.Source)`" $cmdArgs 2>&1"
                # 略過 JVM 印出的 "NOTE: Picked up JDK_JAVA_OPTIONS" 等提示行
                $lines  = @($rawOut | Where-Object { $_ -and $_.ToString().Trim() -ne "" -and $_.ToString() -notmatch '^(NOTE: )?Picked up ' })
                $verOut = if ($key -eq "android") {
                    ($lines | Select-Object -Last 1).ToString().Trim()
                } elseif ($key -eq "llamacpp") {
                    $verLines = @($lines | Where-Object { $_.ToString() -match '^\s*version\s*:' })
                    if ($verLines.Count -gt 0) { $verLines[0].ToString().Trim() }
                    elseif ($lines.Count -gt 0) { ($lines | Select-Object -Last 1).ToString().Trim() }
                    else { "（無輸出）" }
                } else {
                    ($lines | Select-Object -First 1).ToString().Trim()
                }
                $items += @{
                    Key     = $key
                    Ok      = $true
                    Message = $verOut
                }
            } else {
                $actual = if ($cmdInfo) { $cmdInfo.Source } else { "找不到執行檔" }
                $items += @{
                    Key     = $key
                    Ok      = $false
                    Message = "路徑異常 ($actual)"
                }
                $hasError = $true
            }
        }
    }

    $envSummary = @(
        @{ Label = "沙盒家目錄"; Value = $env:USERPROFILE }
    )
    if (-not [string]::IsNullOrWhiteSpace($env:NPM_CONFIG_PREFIX)) {
        $envSummary += @{ Label = "NPM 全域目錄"; Value = $env:NPM_CONFIG_PREFIX }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:UV_PYTHON_INSTALL_DIR)) {
        $envSummary += @{ Label = "UV Python 目錄"; Value = $env:UV_PYTHON_INSTALL_DIR }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:CARGO_HOME)) {
        $envSummary += @{ Label = "Cargo 目錄"; Value = $env:CARGO_HOME }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:GEMINI_CLI_HOME)) {
        $envSummary += @{ Label = "Agy 設定目錄"; Value = $env:GEMINI_CLI_HOME }
    }

    return @{
        Items      = $items
        EnvSummary = $envSummary
        HasError   = $hasError
    }
}

# ==============================================================================
# 本地端 AI 模型設定 (Models\models.json)
# ==============================================================================

function ConvertTo-PlainData {
    # 將 ConvertFrom-Json 產生的 PSCustomObject 遞迴轉為 Hashtable / 陣列，便於讀改寫
    param($InputObject)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [string] -or $InputObject.GetType().IsPrimitive -or $InputObject -is [decimal]) {
        return $InputObject
    }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $h = @{}
        foreach ($k in $InputObject.Keys) { $h[[string]$k] = ConvertTo-PlainData $InputObject[$k] }
        return $h
    }
    if ($InputObject -is [PSCustomObject]) {
        $h = @{}
        foreach ($prop in $InputObject.PSObject.Properties) { $h[$prop.Name] = ConvertTo-PlainData $prop.Value }
        return $h
    }
    if ($InputObject -is [System.Collections.IEnumerable]) {
        $list = New-Object System.Collections.ArrayList
        foreach ($item in $InputObject) { [void]$list.Add((ConvertTo-PlainData $item)) }
        return ,($list.ToArray())
    }
    return $InputObject
}

function Get-ModelsDir {
    param([string]$RootDir)
    return (Join-Path $RootDir "Models")
}

function Get-VramProfile {
    param(
        [string]$RootDir,
        [string]$ProfileKey
    )
    $profiles = (Get-AppConfig -RootDir $RootDir).VramProfiles
    if ($profiles -and $profiles.ContainsKey($ProfileKey)) { return $profiles[$ProfileKey] }
    $defKey = (Get-AppConfig -RootDir $RootDir).AiRuntime.DefaultProfile
    return $profiles[$defKey]
}

function Get-VramProfileKeys {
    param([string]$RootDir)
    $profiles = (Get-AppConfig -RootDir $RootDir).VramProfiles
    return @($profiles.Keys | Sort-Object { $profiles[$_].Order })
}

function Initialize-ModelsConfig {
    # 確保 Models\ 與 models.json 存在（偵測不到時由 sys_config.psd1 預設值初始化），回傳 models.json 路徑
    param([string]$RootDir)

    $modelsDir = Get-ModelsDir -RootDir $RootDir
    if (-not (Test-Path -LiteralPath $modelsDir)) {
        New-Item -ItemType Directory -Path $modelsDir -Force | Out-Null
    }
    $cfgPath = Join-Path $modelsDir "models.json"

    if (Test-Path -LiteralPath $cfgPath) {
        $existing = Read-JsonData -Path $cfgPath
        if ($existing.Count -gt 0 -and $existing.ContainsKey("Models")) { return $cfgPath }
        # 檔案損毀或格式異常：備份後以預設值重建
        $bakPath = "$cfgPath.bak-$((Get-Date).ToString('yyyyMMdd-HHmmss'))"
        try { Move-Item -LiteralPath $cfgPath -Destination $bakPath -Force } catch {}
    }

    $appCfg  = Get-AppConfig -RootDir $RootDir
    $rt      = $appCfg.AiRuntime
    $profile = Get-VramProfile -RootDir $RootDir -ProfileKey $rt.DefaultProfile

    $modelList = @()
    foreach ($m in $appCfg.DefaultModels) {
        $modelList += [PSCustomObject]@{
            Id       = [string]$m.Id
            Name     = [string]$m.Name
            Desc     = [string]$m.Desc
            FileName = [string]$m.FileName
            Url      = [string]$m.Url
        }
    }

    $data = @{
        ActiveModelId    = ""
        SeededDefaults   = @($appCfg.DefaultModels | ForEach-Object { [string]$_.Id })
        ActiveProfileKey = [string]$rt.DefaultProfile
        ServerConfig     = [PSCustomObject]@{
            Host          = [string]$rt.Host
            PreferredPort = [int]$rt.PreferredPort
            GpuLayers     = [int]$profile.GpuLayers
            CtxSize       = [int]$profile.CtxSize
            FlashAttn     = [string]$profile.FlashAttn
            CacheTypeK    = [string]$profile.CacheTypeK
            CacheTypeV    = [string]$profile.CacheTypeV
            Parallel      = [int]$profile.Parallel
            Temp          = [double]$profile.Temp
            OutputLimit   = [int]$profile.OutputLimit
            RepeatPenalty = [double]$profile.RepeatPenalty
        }
        Models           = $modelList
    }
    Write-JsonData -Path $cfgPath -Data $data -Depth 5
    return $cfgPath
}

function Get-ModelsConfig {
    # 讀取並正規化 models.json，回傳純 Hashtable（缺漏欄位以預設檔位補齊）
    param([string]$RootDir)

    $cfgPath = Initialize-ModelsConfig -RootDir $RootDir
    $raw     = ConvertTo-PlainData (Read-JsonData -Path $cfgPath)
    $appCfg  = Get-AppConfig -RootDir $RootDir
    $rt      = $appCfg.AiRuntime

    $profileKey = [string]$raw["ActiveProfileKey"]
    if (-not $appCfg.VramProfiles.ContainsKey($profileKey)) { $profileKey = [string]$rt.DefaultProfile }
    $profile = $appCfg.VramProfiles[$profileKey]

    $srv = if ($raw["ServerConfig"] -is [hashtable]) { $raw["ServerConfig"] } else { @{} }
    $defaults = @{
        Host          = [string]$rt.Host
        PreferredPort = [int]$rt.PreferredPort
        GpuLayers     = [int]$profile.GpuLayers
        CtxSize       = [int]$profile.CtxSize
        FlashAttn     = [string]$profile.FlashAttn
        CacheTypeK    = [string]$profile.CacheTypeK
        CacheTypeV    = [string]$profile.CacheTypeV
        Parallel      = [int]$profile.Parallel
        Temp          = [double]$profile.Temp
        OutputLimit   = [int]$profile.OutputLimit
        RepeatPenalty = [double]$profile.RepeatPenalty
    }
    foreach ($k in $defaults.Keys) {
        if (-not $srv.ContainsKey($k) -or $null -eq $srv[$k] -or [string]::IsNullOrWhiteSpace([string]$srv[$k])) {
            $srv[$k] = $defaults[$k]
        }
    }

    $models = @()
    if ($raw["Models"] -is [System.Collections.IEnumerable] -and $raw["Models"] -isnot [string]) {
        foreach ($m in $raw["Models"]) {
            if ($m -is [hashtable] -and -not [string]::IsNullOrWhiteSpace([string]$m["Id"])) {
                $bound = [string]$m["ProfileKey"]
                if ($bound -and -not $appCfg.VramProfiles.ContainsKey($bound)) { $bound = "" }
                $models += @{
                    Id         = [string]$m["Id"]
                    Name       = [string]$m["Name"]
                    Desc       = [string]$m["Desc"]
                    FileName   = [string]$m["FileName"]
                    Url        = [string]$m["Url"]
                    ProfileKey = $bound
                }
            }
        }
    }

    # 補入新版才加入的預設模型（每個預設模型只植入一次；使用者「徹底刪除」後不會再出現）
    $seeded = if ($raw.ContainsKey("SeededDefaults")) { @($raw["SeededDefaults"] | ForEach-Object { [string]$_ }) }
              else { @($appCfg.LegacySeededModels) }
    $changed = -not $raw.ContainsKey("SeededDefaults")
    foreach ($d in $appCfg.DefaultModels) {
        if ($seeded -contains [string]$d.Id) { continue }
        $seeded += [string]$d.Id
        $changed = $true
        $same = @($models | Where-Object { $_.FileName -ieq [string]$d.FileName }) | Select-Object -First 1
        if ($same) {
            # 使用者先前以自訂網址加入同一檔案：保留其 Id（避免啟用中模型與 OpenCode 綁定失效），未自訂說明時換成內建名稱與說明
            if ([string]$same.Desc -eq "自訂模型") { $same.Name = [string]$d.Name; $same.Desc = [string]$d.Desc }
        } else {
            $models += @{ Id = [string]$d.Id; Name = [string]$d.Name; Desc = [string]$d.Desc; FileName = [string]$d.FileName; Url = [string]$d.Url; ProfileKey = "" }
        }
    }

    $result = @{
        ActiveModelId    = [string]$raw["ActiveModelId"]
        ActiveProfileKey = $profileKey
        SeededDefaults   = $seeded
        ServerConfig     = $srv
        Models           = $models
    }
    if ($changed) { Save-ModelsConfig -RootDir $RootDir -Config $result }
    return $result
}

# 生效檔位：啟用中模型綁定的檔位優先，否則使用全域 ActiveProfileKey
function Get-EffectiveProfileKey {
    param([string]$RootDir, [hashtable]$Config, [string]$ModelId = $null)
    if ($null -eq $ModelId -or $ModelId -eq "") { $ModelId = [string]$Config.ActiveModelId }
    $model = @($Config.Models | Where-Object { $_.Id -eq $ModelId }) | Select-Object -First 1
    $profiles = (Get-AppConfig -RootDir $RootDir).VramProfiles
    if ($model -and $model.ProfileKey -and $profiles.ContainsKey([string]$model.ProfileKey)) { return [string]$model.ProfileKey }
    return [string]$Config.ActiveProfileKey
}

# 依生效檔位改寫 ServerConfig 的推論參數（Host / PreferredPort 不變）
function Update-ServerConfigFromProfile {
    param([string]$RootDir, [hashtable]$Config)
    $prof = Get-VramProfile -RootDir $RootDir -ProfileKey (Get-EffectiveProfileKey -RootDir $RootDir -Config $Config)
    foreach ($k in "GpuLayers", "CtxSize", "OutputLimit", "FlashAttn", "CacheTypeK", "CacheTypeV", "Parallel", "Temp", "RepeatPenalty") {
        $Config.ServerConfig[$k] = $prof[$k]
    }
}

# 偵測顯示卡 VRAM（GB）：優先 nvidia-smi，其次登錄檔 HardwareInformation.qwMemorySize；偵測不到回傳 0
function Get-GpuVramGB {
    if ($null -ne $global:PortableGpuVramGB) { return $global:PortableGpuVramGB }
    $gb = 0
    try {
        $smi = Get-Command "nvidia-smi.exe" -ErrorAction SilentlyContinue
        if ($smi) {
            $mib = @(& $smi.Source --query-gpu=memory.total --format=csv,noheader,nounits 2>$null | ForEach-Object { [int]("$_".Trim()) })
            if ($mib.Count -gt 0) { $gb = [Math]::Round(($mib | Measure-Object -Maximum).Maximum / 1024, 1) }
        }
    } catch {}
    if ($gb -le 0) {
        try {
            $cls = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"
            foreach ($k in @(Get-ChildItem -LiteralPath $cls -ErrorAction SilentlyContinue)) {
                $v = (Get-ItemProperty -LiteralPath $k.PSPath -Name "HardwareInformation.qwMemorySize" -ErrorAction SilentlyContinue)."HardwareInformation.qwMemorySize"
                if ($v) { $gb = [Math]::Max($gb, [Math]::Round([double]$v / 1GB, 1)) }
            }
        } catch {}
    }
    $global:PortableGpuVramGB = $gb
    return $gb
}

function Get-RecommendedProfileKey {
    param([string]$RootDir)
    $gb = Get-GpuVramGB
    if ($gb -le 0) { return $null }
    if ($gb -lt 11) { return "8G" }
    if ($gb -lt 19) { return "12_16G" }
    if ($gb -lt 30) { return "20_24G" }
    return "32G"
}

function Save-ModelsConfig {
    param(
        [string]$RootDir,
        [hashtable]$Config
    )
    $cfgPath = Join-Path (Get-ModelsDir -RootDir $RootDir) "models.json"
    $modelList = @()
    foreach ($m in $Config.Models) {
        $entry = [ordered]@{
            Id       = [string]$m.Id
            Name     = [string]$m.Name
            Desc     = [string]$m.Desc
            FileName = [string]$m.FileName
            Url      = [string]$m.Url
        }
        if ($m.ProfileKey) { $entry.ProfileKey = [string]$m.ProfileKey }
        $modelList += [PSCustomObject]$entry
    }
    $data = @{
        ActiveModelId    = [string]$Config.ActiveModelId
        SeededDefaults   = @($Config.SeededDefaults | Where-Object { $_ })
        ActiveProfileKey = [string]$Config.ActiveProfileKey
        ServerConfig     = [PSCustomObject]$Config.ServerConfig
        Models           = $modelList
    }
    Write-JsonData -Path $cfgPath -Data $data -Depth 5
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

function Get-ToolFilterDefinitions {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $appCfg   = Get-AppConfig -RootDir $RootDir
    $toolsCfg = $appCfg.Tools
    $catMeta  = if ($appCfg.Categories) { $appCfg.Categories } else { @{} }

    $filters = @(
        @{ Key = "ALL";       Label = "全部顯示"; FilterScript = { param($r) $true } }
        @{ Key = "INSTALLED"; Label = "僅已安裝"; FilterScript = { param($r) $r.IsInstalled } }
    )

    $usedCats = @($toolsCfg.Values | ForEach-Object { $_.Category } | Where-Object { $_ } | Select-Object -Unique)
    $sortedCats = $usedCats | Sort-Object {
        if ($catMeta.ContainsKey($_) -and $catMeta[$_].Order) { $catMeta[$_].Order } else { 999 }
    }, { $_ }

    foreach ($cat in $sortedCats) {
        $label  = if ($catMeta.ContainsKey($cat) -and $catMeta[$cat].Label) { $catMeta[$cat].Label } else { "僅 $cat" }
        $catVal = $cat
        $filters += @{
            Key          = "CAT_$catVal"
            Label        = $label
            FilterScript = { param($r) $r.Category -eq $catVal }.GetNewClosure()
        }
    }

    return $filters
}

if ($MyInvocation.MyCommand.ScriptBlock.Module) {
    $exports = @(
        "Restore-BaseEnvironment", "Get-SystemArch", "Get-AppConfig", "Get-AppVersion", "Get-ToolsConfig", "Get-ToolMeta",
        "Read-JsonData", "Write-JsonData",
        "Get-InstalledManifest", "Get-InstalledToolVersion", "Get-InstalledToolVariant", "Get-ToolState", "Save-ToolState", "Set-ToolState",
        "Test-ToolInstalled", "Test-ToolEnabled", "Get-ToolDependents",
        "Set-SandboxEnvironment", "Initialize-PortableDirs", "Import-AgentEnvFile", "Get-UvPythonExe",
        "Invoke-ResumableDownload", "Get-Portable7Zip",
        "Clear-ToolDirectory", "Expand-PortableArchive", "Complete-ToolInstall", "Remove-InstalledToolRecord",
        "Install-DirectCopyPackage", "Install-SingleBinaryPackage", "Install-NestedDirPackage", "Install-DirectArchivePackage",
        "Invoke-ToolInstaller", "Mount-PortableProfile", "Get-EnvironmentCheckReport", "Get-GitHubLatestTag", "Get-ToolFilterDefinitions",
        "ConvertTo-PlainData", "Get-ModelsDir", "Get-VramProfile", "Get-VramProfileKeys",
        "Initialize-ModelsConfig", "Get-ModelsConfig", "Save-ModelsConfig",
        "Get-EffectiveProfileKey", "Update-ServerConfigFromProfile", "Get-GpuVramGB", "Get-RecommendedProfileKey"
    )
    Export-ModuleMember -Function $exports
}

