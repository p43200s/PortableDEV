param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "opencode", [string]$Mode = "install")
$ErrorActionPreference = "Stop"
if (-not (Get-Module -Name "ui_core"))  { Import-Module (Join-Path $PSScriptRoot "ui_core.psm1") -Global }
if (-not (Get-Module -Name "sys_core")) { Import-Module (Join-Path $PSScriptRoot "sys_core.psm1") -Global }

$meta    = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$winArch = Get-SystemArch

$tag = Get-GitHubLatestTag -Repo "anomalyco/opencode"
$ver = $tag.TrimStart('v')
$url = "https://github.com/anomalyco/opencode/releases/download/$tag/opencode-windows-$winArch.zip"

if ($Mode -eq "query") { return @{ Version = $ver; Url = $url } }

$pkgFile = Get-CachedPackage -RootDir $RootDir -Url $url -FileName "opencode-$ver-$winArch.zip" -DisplayName "$($meta.Name) $ver"
Install-ZipSingleBinary -RootDir $RootDir -Meta $meta -ZipPath $pkgFile -ExeFilter "opencode*.exe" -TargetExeName "opencode.exe" -Version $ver