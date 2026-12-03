param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "codex", [string]$Mode = "install")
$ErrorActionPreference = "Stop"
if (-not (Get-Module -Name "ui_core"))  { Import-Module (Join-Path $PSScriptRoot "ui_core.psm1") -Global }
if (-not (Get-Module -Name "sys_core")) { Import-Module (Join-Path $PSScriptRoot "sys_core.psm1") -Global }

$meta      = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$arch      = Get-SystemArch
$targetTri = if ($arch -eq "arm64") { "aarch64-pc-windows-msvc" } else { "x86_64-pc-windows-msvc" }

$tag = Get-GitHubLatestTag -Repo "openai/codex"
$ver = $tag -replace '^(rust-)?v', ''
$url = "https://github.com/openai/codex/releases/download/$tag/codex-$targetTri.exe.zip"

if ($Mode -eq "query") { return @{ Version = $ver; Url = $url } }

$pkgFile = Get-CachedPackage -RootDir $RootDir -Url $url -FileName "codex-$ver-$arch.zip" -DisplayName "$($meta.Name) $ver"
Install-ZipSingleBinary -RootDir $RootDir -Meta $meta -ZipPath $pkgFile -ExeFilter "codex*.exe" -TargetExeName "codex.exe" -Version $ver