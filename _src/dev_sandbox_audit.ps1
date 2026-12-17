# ==============================================================================
# dev_sandbox_audit.ps1 - 沙盒洩漏檢測（開發用，不封裝進單一執行檔）
# 先對主機使用者目錄拍快照，掛載完整開發環境並執行各工具常用指令，再列出主機上新增或變動的項目
# ==============================================================================

param([string]$RootDir = (Split-Path -Parent $PSScriptRoot), [int]$Depth = 2)
$ErrorActionPreference = "Stop"
$env:PORTABLE_DEV_ROOT = $RootDir

Import-Module (Join-Path $PSScriptRoot "sys_core.psm1") -Global -Force
Import-Module (Join-Path $PSScriptRoot "ui_toolkit.psm1") -Global -Force
# 允許對「另一個根目錄」（例如實際使用中的安裝）執行檢測：設定一律取自本原始碼目錄
$global:PortableAppConfig = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot "sys_config.psd1")

# 主機目錄一律以 Windows API 取得（不受本程序環境變數影響）
$hostProfile = [Environment]::GetFolderPath("UserProfile")
$hostTemp    = [System.IO.Path]::GetTempPath()
if ($env:TEMP -and $env:TEMP -notlike "$RootDir*") { $hostTemp = $env:TEMP }
$watchDirs = @(
    @{ Path = $hostProfile;                                        Depth = 0 }
    @{ Path = [Environment]::GetFolderPath("ApplicationData");      Depth = $Depth }
    @{ Path = [Environment]::GetFolderPath("LocalApplicationData"); Depth = $Depth }
    @{ Path = $hostTemp;                                           Depth = 0 }
    @{ Path = [Environment]::GetFolderPath("Desktop");              Depth = 0 }
    @{ Path = [Environment]::GetFolderPath("MyDocuments");          Depth = 1 }
)

# 主機上本來就會持續變動、與本工具無關的路徑
$noise = '\\(Microsoft|Packages|Temp\\[^\\]*\.(tmp|etl|log)|ConnectedDevicesPlatform|D3DSCache|CrashDumps|NVIDIA Corporation\\NvBackend|Google\\Chrome|Mozilla|Comms|Windows)\b'

function Get-HostSnapshot {
    $map = @{}
    foreach ($w in $watchDirs) {
        if (-not $w.Path -or -not (Test-Path -LiteralPath $w.Path)) { continue }
        $map[$w.Path] = (Get-Item -LiteralPath $w.Path -Force).LastWriteTimeUtc
        foreach ($i in @(Get-ChildItem -LiteralPath $w.Path -Force -Recurse -Depth $w.Depth -ErrorAction SilentlyContinue)) {
            $map[$i.FullName] = $i.LastWriteTimeUtc
        }
    }
    return $map
}

Write-Host "[INFO] 主機快照中..." -ForegroundColor Cyan
$before = Get-HostSnapshot
$start  = Get-Date

Initialize-PortableDirs -RootDir $RootDir
$devTools = @("git", "jdk25", "uv", "rust", "nodejs", "llamacpp", "agy", "codex", "claude", "opencode")
$mounted  = @(Mount-PortableProfile -RootDir $RootDir -ToolKeys $devTools)
Write-Host "[INFO] 已掛載：$($mounted -join ', ')" -ForegroundColor Cyan
Write-Host "[INFO] TEMP = $env:TEMP" -ForegroundColor DarkGray

$report = Get-EnvironmentCheckReport -RootDir $RootDir -MountedToolKeys $mounted
Show-EnvironmentReport -Report $report

$probes = @(
    @{ Tool = "nodejs";   Cmd = "npm config get cache" }
    @{ Tool = "nodejs";   Cmd = "npm config get prefix" }
    @{ Tool = "uv";       Cmd = "uv python list --only-installed" }
    @{ Tool = "uv";       Cmd = "uv cache dir" }
    @{ Tool = "rust";     Cmd = "rustup show home" }
    @{ Tool = "rust";     Cmd = "cargo --version" }
    @{ Tool = "git";      Cmd = "git config --global --list --show-origin" }
    @{ Tool = "jdk25";    Cmd = "java -XshowSettings:properties -version" }
    @{ Tool = "claude";   Cmd = "claude --version" }
    @{ Tool = "opencode"; Cmd = "opencode --version" }
    @{ Tool = "codex";    Cmd = "codex -V" }
    @{ Tool = "agy";      Cmd = "agy --version" }
)
foreach ($p in $probes) {
    if ($mounted -notcontains $p.Tool) { continue }
    Write-Host "`n> $($p.Cmd)" -ForegroundColor Yellow
    $out = cmd /c "$($p.Cmd) 2>&1"
    @($out | Where-Object { $_ -match 'home|cache|prefix|file:|\d' } | Select-Object -First 6) | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
}

Restore-BaseEnvironment
Start-Sleep -Seconds 1
$after = Get-HostSnapshot

$changes = @()
foreach ($k in $after.Keys) {
    if ($k -match $noise) { continue }
    if (-not $before.ContainsKey($k)) { $changes += "[新增] $k" }
    elseif ($after[$k] -ne $before[$k] -and $after[$k] -ge $start.ToUniversalTime()) {
        # 目錄本身的時間戳只在其子項目有新增時才算數，避免重複列出
        if (-not (Test-Path -LiteralPath $k -PathType Container)) { $changes += "[修改] $k" }
    }
}

Write-Host ""
if ($changes.Count -eq 0) {
    Write-Host "[ OK ] 未偵測到主機使用者目錄的新增或修改。" -ForegroundColor Green
} else {
    Write-Host "[WARN] 偵測到 $($changes.Count) 個主機項目變動：" -ForegroundColor Yellow
    $changes | Sort-Object | ForEach-Object { Write-Host "  $_" }
}
