param([string]$RootDir, [string]$ToolKey = "codex", [string]$Mode = "install")
$ErrorActionPreference = "Stop"
$modRoot = Split-Path -Parent $PSScriptRoot
if (-not (Get-Module -Name "ui"))   { Import-Module (Join-Path $modRoot "ui.psm1") -Global }
if (-not (Get-Module -Name "core")) { Import-Module (Join-Path $modRoot "core.psm1") -Global }

$meta = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey

$arch      = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
$targetTri = if ($arch -eq "ARM64") { "aarch64-pc-windows-msvc" } else { "x86_64-pc-windows-msvc" }

$tag       = Get-GitHubLatestTag -Repo "openai/codex"
$ver       = $tag -replace '^(rust-)?v', ''
$assetName = "codex-$targetTri.exe.zip"
$url       = "https://github.com/openai/codex/releases/download/$tag/$assetName"

if ($Mode -eq "query") { return @{ Version = $ver; Url = $url } }

$pkgFile   = Get-CachedPackage -RootDir $RootDir -Url $url -FileName "codex-$ver-$arch.zip" -DisplayName "$($meta.Name) $ver"
$targetDir = Join-Path $RootDir "apps\$($meta.Dir)"
$tmpDir    = Join-Path $RootDir "apps\_cache\tmp_codex"

if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force }
Expand-Archive -Path $pkgFile -DestinationPath $tmpDir -Force

$exeItem = Get-ChildItem -Path $tmpDir -Filter "codex*.exe" -Recurse | Select-Object -First 1
if (-not $exeItem) {
    throw "在解壓縮目錄中找不到 Codex 執行檔 ($tmpDir)"
}

Clear-ToolDirectory -TargetDir $targetDir
New-Item -ItemType Directory -Path $targetDir -Force | Out-Null

$destExe = Join-Path $targetDir "codex.exe"
Move-Item -Path $exeItem.FullName -Destination $destExe -Force
Unblock-File -Path $destExe -ErrorAction SilentlyContinue
Remove-Item $tmpDir -Recurse -Force

Complete-ToolInstall -RootDir $RootDir -DirName $meta.Dir -Version $ver