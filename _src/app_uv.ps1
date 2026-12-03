param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "uv", [string]$Mode = "install")
$ErrorActionPreference = "Stop"
if (-not (Get-Module -Name "ui_core"))  { Import-Module (Join-Path $PSScriptRoot "ui_core.psm1") -Global }
if (-not (Get-Module -Name "sys_core")) { Import-Module (Join-Path $PSScriptRoot "sys_core.psm1") -Global }

$meta      = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$arch      = Get-SystemArch
$assetName = if ($arch -eq "arm64") { "uv-aarch64-pc-windows-msvc.zip" } else { "uv-x86_64-pc-windows-msvc.zip" }

$tag = Get-GitHubLatestTag -Repo "astral-sh/uv"
$ver = $tag.TrimStart('v')
$url = "https://github.com/astral-sh/uv/releases/download/$tag/$assetName"

if ($Mode -eq "query") { return @{ Version = $ver; Url = $url } }

$pkgFile   = Get-CachedPackage -RootDir $RootDir -Url $url -FileName "uv-$ver-$arch.zip" -DisplayName "$($meta.Name) $ver"
$targetDir = Join-Path $RootDir "apps\$($meta.Dir)"

Install-ZipSingleBinary -RootDir $RootDir -Meta $meta -ZipPath $pkgFile -ExeFilter "*.exe" -Version $ver

Set-SandboxEnvironment -RootDir $RootDir
$env:UV_PYTHON_INSTALL_DIR = Join-Path $RootDir "data\.uv\python"
$env:UV_PYTHON_BIN_DIR     = Join-Path $RootDir "data\.local\bin"
$env:UV_CACHE_DIR          = Join-Path $RootDir "data\.uv\cache"
$env:UV_PYTHON_PREFERENCE  = "only-managed"
$uvExe = Join-Path $targetDir "uv.exe"

Write-Status -Level "INFO" -Message "正在透過 uv 檢查並安裝受管 Python 環境至沙盒..."

$prevErrPref = $ErrorActionPreference
$ErrorActionPreference = "Continue"
try {
    & $uvExe python install --default
    if ($LASTEXITCODE -ne 0) {
        Write-Status -Level "WARN" -Message "偵測到 --default 參數不相容，改用標準模式安裝受管 Python..."
        & $uvExe python install
        if ($LASTEXITCODE -ne 0) {
            throw "uv 受管 Python 安裝失敗 (結束代碼: $LASTEXITCODE)"
        }
    }
} finally {
    $ErrorActionPreference = $prevErrPref
}