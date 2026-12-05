param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "uv", [string]$Mode = "install")
$ErrorActionPreference = "Stop"

$meta      = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$arch      = Get-SystemArch
$assetName = if ($arch -eq "arm64") { "uv-aarch64-pc-windows-msvc.zip" } else { "uv-x86_64-pc-windows-msvc.zip" }

$tag = Get-GitHubLatestTag -Repo "astral-sh/uv"
$ver = $tag.TrimStart('v')
$url = "https://github.com/astral-sh/uv/releases/download/$tag/$assetName"

if ($Mode -eq "query") { return @{ Version = $ver; Url = $url } }

$pkgFile   = Invoke-ResumableDownload -Url $url -DestinationDir (Join-Path $RootDir "apps") -FileName "uv-$ver-$arch.zip" -DisplayName "$($meta.Name) $ver" -KeepInCache
$targetDir = Join-Path $RootDir "apps\$($meta.Dir)"

Install-SingleBinaryPackage -RootDir $RootDir -ToolKey $ToolKey -DirName $meta.Dir -ArchivePath $pkgFile -ExeFilter "*.exe" -Version $ver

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

# 尋找實際安裝的受管 python.exe 實體路徑，並替換掉容易在可攜環境失效的 trampoline 跳板
$realPyExe = Get-UvPythonExe -RootDir $RootDir
if ($realPyExe) {
    $localBinDir = Join-Path $RootDir "data\.local\bin"
    if (-not (Test-Path -LiteralPath $localBinDir)) {
        New-Item -ItemType Directory -Path $localBinDir -Force | Out-Null
    }
    foreach ($shimName in @("python.exe", "python3.exe", "pythonw.exe")) {
        $oldShim = Join-Path $localBinDir $shimName
        if (Test-Path -LiteralPath $oldShim) {
            Remove-Item -LiteralPath $oldShim -Force -ErrorAction SilentlyContinue
        }
    }
    # 計算相對於 PortableDEV 根目錄的動態路徑批次檔（隨身碟換磁碟代號也不會失效）
    $relPyPath = $realPyExe.FullName.Substring($RootDir.Length).TrimStart('\')
    $batContent = "@echo off`r`n`"%~dp0..\..\..\$relPyPath`" %*`r`n"
    $asciiNoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText((Join-Path $localBinDir "python.cmd"), $batContent, $asciiNoBom)
    [System.IO.File]::WriteAllText((Join-Path $localBinDir "python3.cmd"), $batContent, $asciiNoBom)
}

