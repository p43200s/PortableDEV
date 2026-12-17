param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "rust", [string]$Mode = "install")
$ErrorActionPreference = "Stop"

# ==============================================================================
# Rust 工具鏈（rustup + cargo）
#   RUSTUP_HOME = apps\Rust\rustup（工具鏈本體）
#   CARGO_HOME  = apps\Rust\cargo （rustup / cargo / rustc 代理程式、crates 快取與 cargo install 的工具）
#   全部位於 apps\Rust：移除工具時一併清除；更新時以 rustup 就地更新，不重新下載整套工具鏈
# ==============================================================================

$meta = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$arch = Get-SystemArch

# 線上版本以 Rust 官方 GitHub 最新正式版標籤（如 1.92.0）為準，與 rustc --version 比對
$latestVer = (Get-GitHubLatestTag -Repo "rust-lang/rust").TrimStart('v')
if ($Mode -eq "query") { return @{ Version = $latestVer; Url = "https://github.com/rust-lang/rust/releases/tag/$latestVer" } }

$cpu       = if ($arch -eq "arm64") { "aarch64" } else { "x86_64" }
$targetDir = Join-Path $RootDir "apps\$($meta.Dir)"
$rustupDir = Join-Path $targetDir "rustup"
$cargoDir  = Join-Path $targetDir "cargo"
$cargoBin  = Join-Path $cargoDir "bin"
$rustupExe = Join-Path $cargoBin "rustup.exe"

# ==============================================================================
# 工具鏈變體（GNU 自帶連結器 / MSVC 需主機安裝 Visual Studio Build Tools）
# ==============================================================================

function Test-MsvcBuildTools {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path -LiteralPath $vswhere)) { return $false }
    $component = if ($arch -eq "arm64") { "Microsoft.VisualStudio.Component.VC.Tools.ARM64" } else { "Microsoft.VisualStudio.Component.VC.Tools.x86.x64" }
    $found = & $vswhere -latest -products * -requires $component -property installationPath 2>$null
    return -not [string]::IsNullOrWhiteSpace(($found | Out-String))
}

$hasMsvc     = Test-MsvcBuildTools
$msvcHint    = if ($hasMsvc) { "已偵測到主機的 Visual Studio C++ 建置工具" } else { "未偵測到 Visual Studio C++ 建置工具，選用後將無法連結" }
$variantDefs = @(
    @{ Key = "gnu"; Order = 1; Short = "GNU"; Triple = "$cpu-pc-windows-gnu"; Label = "GNU 工具鏈（建議）"
       Desc = "$cpu-pc-windows-gnu：自帶 MinGW 連結器，免安裝、免系統管理員權限，隨身碟可直接使用" }
    @{ Key = "msvc"; Order = 2; Short = "MSVC"; Triple = "$cpu-pc-windows-msvc"; Label = "MSVC 工具鏈"
       Desc = "$cpu-pc-windows-msvc：Windows 官方 ABI，需主機另外安裝 Visual Studio Build Tools（$msvcHint）" }
)
# rustup 尚未提供 aarch64-pc-windows-gnu 主機工具鏈
if ($arch -eq "arm64") { $variantDefs = @($variantDefs | Where-Object { $_.Key -eq "msvc" }) }

$installed        = (Test-ToolInstalled -RootDir $RootDir -ToolKey $ToolKey) -and (Test-Path -LiteralPath $rustupExe)
$installedVer     = if ($installed) { Get-InstalledToolVersion -RootDir $RootDir -ToolKey $ToolKey } else { $null }
$installedVariant = if ($installed) { Get-InstalledToolVariant -RootDir $RootDir -ToolKey $ToolKey } else { $null }
$installedShort   = ($variantDefs | Where-Object { $_.Key -eq $installedVariant } | ForEach-Object { $_.Short } | Select-Object -First 1)

# 已安裝的工具鏈排在第一位，直接按 Enter 即為「維持原工具鏈更新」
$orderedDefs = @($variantDefs | Sort-Object { if ($_.Key -eq $installedVariant) { 0 } else { 1 } }, { $_.Order })
$numKey  = 0
$options = foreach ($d in $orderedDefs) {
    $numKey++
    $descText = [string]$d.Desc
    if ($d.Key -eq $installedVariant) { $descText += "（目前已安裝）" }
    @{ Key = "$numKey"; Label = [string]$d.Label; Desc = $descText; Value = [string]$d.Key }
}

$pickedKey = Select-MenuOption -Subtitle "安裝 Rust - 選擇工具鏈" -Options @($options) -RootDir $RootDir `
    -CancelDesc "取消安裝 Rust" `
    -Header {
        Write-Host "  最新穩定版：$latestVer" -ForegroundColor Cyan
        if ($installed) {
            $curText = if ($installedShort) { "$installedVer [$installedShort]" } else { "$installedVer" }
            Write-Host "  目前安裝　：$curText" -ForegroundColor Cyan
        }
        Write-Host "  選擇原則：不確定時選 GNU；需要連結 MSVC 專用 C/C++ 函式庫時才選 MSVC" -ForegroundColor DarkGray
    }

if (-not $pickedKey) {
    Write-Status -Level "SKIP" -Message "已取消 $($meta.Name) 安裝。"
    return
}

$def = $variantDefs | Where-Object { $_.Key -eq $pickedKey } | Select-Object -First 1
if ($def.Key -eq "msvc" -and -not $hasMsvc) {
    Write-Status -Level "WARN" -Message "未偵測到 Visual Studio C++ 建置工具：MSVC 工具鏈可安裝，但 cargo build 時會找不到 link.exe。"
    if (-not (Confirm-CursorYesNo -Prompt "仍要安裝 MSVC 工具鏈嗎？" -DefaultYes $false)) {
        Write-Status -Level "SKIP" -Message "已取消 $($meta.Name) 安裝。"
        return
    }
}

if ($installed -and ($installedVariant -eq $def.Key) -and ($installedVer -eq $latestVer)) {
    Write-Status -Level "SKIP" -Message "$($meta.Name) [$($def.Short)] 已是最新版本 ($latestVer)，跳過更新。"
    return
}

# ==============================================================================
# 安裝 / 更新
# ==============================================================================

Set-SandboxEnvironment -RootDir $RootDir
$env:RUSTUP_HOME = $rustupDir
$env:CARGO_HOME  = $cargoDir
$env:PATH        = "$cargoBin;$env:PATH"

function Invoke-Rustup {
    param([string[]]$ArgList, [string]$FailMessage)
    & $rustupExe @ArgList
    if ($LASTEXITCODE -ne 0) { throw "$FailMessage (結束代碼: $LASTEXITCODE)" }
}

$prevErrPref = $ErrorActionPreference
$ErrorActionPreference = "Continue"
try {
    if (-not $installed) {
        # 全新安裝：下載官方 rustup-init 並校驗 SHA-256
        $initUrl   = "https://static.rust-lang.org/rustup/dist/$cpu-pc-windows-msvc/rustup-init.exe"
        $shaRaw    = Invoke-RestMethod -Uri "$initUrl.sha256" -TimeoutSec 20
        $expected  = ([regex]::Match([string]$shaRaw, '[0-9a-fA-F]{64}')).Value.ToLowerInvariant()
        if ([string]::IsNullOrEmpty($expected)) { throw "無法取得 rustup-init.exe 的 SHA-256 校驗碼。" }

        # rustup-init 網址不含版本號，快取檔名以校驗碼區分，官方更新後自動重新下載
        $initFile = Invoke-ResumableDownload -Url $initUrl -DestinationDir (Join-Path $RootDir "apps") `
            -FileName "rustup-init-$arch-$($expected.Substring(0, 12)).exe" -DisplayName "rustup-init ($arch)" -KeepInCache
        $actual = (Get-FileHash -LiteralPath $initFile -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $expected) {
            Remove-Item -LiteralPath $initFile -Force -ErrorAction SilentlyContinue
            throw "rustup-init.exe SHA-256 校驗失敗（已刪除快取檔，請重試）。預期: $expected，實際: $actual"
        }
        Write-Status -Level "OK" -Message "SHA-256 校驗通過。"
        Unblock-File -LiteralPath $initFile -ErrorAction SilentlyContinue

        Clear-ToolDirectory -TargetDir $targetDir
        Remove-InstalledToolRecord -RootDir $RootDir -ToolKey $ToolKey
        New-Item -ItemType Directory -Path $rustupDir, $cargoDir -Force | Out-Null

        # --no-modify-path：不寫入使用者 PATH 與「新增/移除程式」登錄項目
        Write-Status -Level "INFO" -Message "正在安裝 Rust 穩定版工具鏈（$($def.Triple)，含 rustfmt / clippy），約需下載 300 MB..."
        & $initFile -y --no-modify-path --profile minimal --default-host $def.Triple --default-toolchain stable --component rustfmt,clippy
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $rustupExe)) {
            throw "rustup-init 安裝失敗 (結束代碼: $LASTEXITCODE)"
        }
    } else {
        # 已安裝：就地更新，保留 crates 快取與 cargo install 安裝的工具
        if ($installedVariant -and $installedVariant -ne $def.Key) {
            Write-Status -Level "INFO" -Message "正在切換工具鏈：$installedShort → $($def.Short)..."
        } else {
            Write-Status -Level "INFO" -Message "正在以 rustup 就地更新 Rust 穩定版工具鏈..."
        }
        Invoke-Rustup -ArgList @("self", "update") -FailMessage "rustup 自我更新失敗"
        Invoke-Rustup -ArgList @("set", "default-host", $def.Triple) -FailMessage "設定預設主機工具鏈失敗"
        Invoke-Rustup -ArgList @("toolchain", "install", "stable-$($def.Triple)", "--profile", "minimal", "--component", "rustfmt,clippy") -FailMessage "Rust 工具鏈安裝 / 更新失敗"
        Invoke-Rustup -ArgList @("default", "stable-$($def.Triple)") -FailMessage "設定預設工具鏈失敗"

        # 移除切換前的舊工具鏈以節省空間
        $oldDef = $variantDefs | Where-Object { $_.Key -eq $installedVariant } | Select-Object -First 1
        if ($oldDef -and $oldDef.Key -ne $def.Key) {
            & $rustupExe toolchain uninstall "stable-$($oldDef.Triple)"
        }
    }

    $rustcOut = (& (Join-Path $cargoBin "rustc.exe") --version 2>&1 | Out-String).Trim()
} finally {
    $ErrorActionPreference = $prevErrPref
}

if ($rustcOut -notmatch '^rustc\s+(\d+\.\d+\.\d+)') {
    throw "安裝後無法執行 rustc：$rustcOut"
}
$rustcVer = $Matches[1]

Get-ChildItem -LiteralPath $cargoBin -Filter "*.exe" -File -ErrorAction SilentlyContinue |
    ForEach-Object { Unblock-File -LiteralPath $_.FullName -ErrorAction SilentlyContinue }

Complete-ToolInstall -RootDir $RootDir -ToolKey $ToolKey -Version $rustcVer -Variant $def.Key

# ==============================================================================
# VS Code 已安裝時一併安裝 rust-analyzer 擴充套件
# ==============================================================================

if (Test-ToolInstalled -RootDir $RootDir -ToolKey "vscode") {
    $vsMeta  = Get-ToolMeta -RootDir $RootDir -ToolKey "vscode"
    $codeCmd = Join-Path $RootDir "apps\$($vsMeta.Dir)\bin\code.cmd"
    if (Test-Path -LiteralPath $codeCmd) {
        $vsPaths = if (Get-Command "Invoke-SvcRuntime" -ErrorAction SilentlyContinue) {
            Invoke-SvcRuntime -RootDir $RootDir -Target "vscode" -Action "init"
        } else {
            & (Join-Path $PSScriptRoot "svc_runtime.ps1") -RootDir $RootDir -Target "vscode" -Action "init"
        }
        $env:VSCODE_PORTABLE = $vsPaths.DataDir
        $ext = "rust-lang.rust-analyzer"

        $ErrorActionPreference = "Continue"
        try {
            $installedExts = & $codeCmd --user-data-dir "$($vsPaths.UserDataDir)" --extensions-dir "$($vsPaths.ExtensionsDir)" --list-extensions 2>&1 | Out-String
            if ($installedExts -match [regex]::Escape($ext)) {
                Write-Status -Level "SKIP" -Message "擴充套件已存在: $ext"
            } else {
                Write-Status -Level "INFO" -Message "正在安裝 VS Code 擴充套件: $ext ..."
                & $codeCmd --user-data-dir "$($vsPaths.UserDataDir)" --extensions-dir "$($vsPaths.ExtensionsDir)" --install-extension $ext --force
            }
        } finally {
            $ErrorActionPreference = $prevErrPref
        }
    }
}

if ($def.Key -eq "gnu") {
    Write-Status -Level "INFO" -Message "GNU 工具鏈可直接編譯純 Rust 專案；需要編譯 C/C++ 原始碼的 crate（cc / bindgen 等）須另備 gcc / clang。"
}
