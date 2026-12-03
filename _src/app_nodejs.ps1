param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "nodejs", [string]$Mode = "install")
$ErrorActionPreference = "Stop"
if (-not (Get-Module -Name "ui_core"))  { Import-Module (Join-Path $PSScriptRoot "ui_core.psm1") -Global }
if (-not (Get-Module -Name "sys_core")) { Import-Module (Join-Path $PSScriptRoot "sys_core.psm1") -Global }

$meta     = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$nodeArch = Get-SystemArch

$index = Invoke-RestMethod "https://nodejs.org/dist/index.json"
$lts   = $index | Where-Object { $_.lts -ne $false } | Select-Object -First 1
$ver   = $lts.version.TrimStart('v')
$url   = "https://nodejs.org/dist/v$ver/node-v$ver-win-$nodeArch.zip"

if ($Mode -eq "query") { return @{ Version = $ver; Url = $url } }

$pkgFile = Get-CachedPackage -RootDir $RootDir -Url $url -FileName "nodejs-$ver-$nodeArch.zip" -DisplayName "$($meta.Name) $ver"
Install-ZipInnerDir -RootDir $RootDir -Meta $meta -ZipPath $pkgFile -DirFilter "node-*" -Version $ver