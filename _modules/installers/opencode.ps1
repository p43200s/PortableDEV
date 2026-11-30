param([string]$RootDir, [string]$ToolKey = "opencode", [string]$Mode = "install")
$ErrorActionPreference = "Stop"
$modRoot = Split-Path -Parent $PSScriptRoot
if (-not (Get-Module -Name "ui"))   { Import-Module (Join-Path $modRoot "ui.psm1") -Global }
if (-not (Get-Module -Name "core")) { Import-Module (Join-Path $modRoot "core.psm1") -Global }

$meta = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey

$arch      = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
$winArch   = if ($arch -eq "ARM64") { "arm64" } else { "x64" }

$tag       = Get-GitHubLatestTag -Repo "anomalyco/opencode"
$ver       = $tag.TrimStart('v')
$assetName = "opencode-windows-$winArch.zip"
$url       = "https://github.com/anomalyco/opencode/releases/download/$tag/$assetName"

if ($Mode -eq "query") { return @{ Version = $ver; Url = $url } }

$pkgFile   = Get-CachedPackage -RootDir $RootDir -Url $url -FileName "opencode-$ver-$winArch.zip" -DisplayName "$($meta.Name) $ver"
$targetDir = Join-Path $RootDir "apps\$($meta.Dir)"
$tmpDir    = Join-Path $RootDir "apps\_cache\tmp_opencode"

if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force }
Expand-Archive -Path $pkgFile -DestinationPath $tmpDir -Force

$exeItem = Get-ChildItem -Path $tmpDir -Filter "opencode*.exe" -Recurse | Select-Object -First 1
if (-not $exeItem) {
    throw "在解壓縮目錄中找不到 OpenCode 執行檔 ($tmpDir)"
}

Clear-ToolDirectory -TargetDir $targetDir
New-Item -ItemType Directory -Path $targetDir -Force | Out-Null

$destExe = Join-Path $targetDir "opencode.exe"
Move-Item -Path $exeItem.FullName -Destination $destExe -Force
Unblock-File -Path $destExe -ErrorAction SilentlyContinue
Remove-Item $tmpDir -Recurse -Force

Complete-ToolInstall -RootDir $RootDir -DirName $meta.Dir -Version $ver