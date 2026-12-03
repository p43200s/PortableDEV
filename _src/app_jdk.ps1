param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "jdk25", [string]$Mode = "install")
$ErrorActionPreference = "Stop"
if (-not (Get-Module -Name "ui_core"))  { Import-Module (Join-Path $PSScriptRoot "ui_core.psm1") -Global }
if (-not (Get-Module -Name "sys_core")) { Import-Module (Join-Path $PSScriptRoot "sys_core.psm1") -Global }

$meta  = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$major = $meta.MajorVersion
$arch  = if ((Get-SystemArch) -eq "arm64") { "aarch64" } else { "x64" }

$api = Invoke-RestMethod "https://api.adoptium.net/v3/assets/latest/$major/hotspot?architecture=$arch&image_type=jdk&os=windows&vendor=eclipse"
$ver = $api[0].version.semver
$url = $api[0].binary.package.link

if ($Mode -eq "query") { return @{ Version = $ver; Url = $url } }

$safeVer = $ver -replace '\+', '_'
$pkgFile = Get-CachedPackage -RootDir $RootDir -Url $url -FileName "jdk$major-$safeVer-$arch.zip" -DisplayName "$($meta.Name) $ver"
Install-ZipInnerDir -RootDir $RootDir -Meta $meta -ZipPath $pkgFile -Version $ver