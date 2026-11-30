$ErrorActionPreference = "Stop"
$RootDir    = Split-Path -Parent $PSScriptRoot
$modulesDir = Join-Path $RootDir "_modules"

Import-Module (Join-Path $modulesDir "ui.psm1") -Force
Import-Module (Join-Path $modulesDir "core.psm1") -Force

$verTag  = (Get-AppConfig -RootDir $RootDir).AppVer
$outName = "PortableDEV_$verTag.bat"
$outPath = Join-Path $RootDir $outName

$toolsRaw = Get-Content (Join-Path $modulesDir "tools.psd1") -Raw -Encoding UTF8

$uiRaw = (Get-Content (Join-Path $modulesDir "ui.psm1") -Raw -Encoding UTF8) -replace '(?m)^\s*Export-ModuleMember.*$', ''
$uiB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($uiRaw))

$coreRaw = (Get-Content (Join-Path $modulesDir "core.psm1") -Raw -Encoding UTF8) -replace '(?m)^\s*Export-ModuleMember.*$', ''
$coreB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($coreRaw))

$installerFuncs = New-Object System.Text.StringBuilder
foreach ($file in (Get-ChildItem (Join-Path $modulesDir "installers") -Filter "*.ps1" | Sort-Object Name)) {
    $code = (Get-Content $file.FullName -Raw -Encoding UTF8) `
        -replace '(?m)^\s*\$modRoot\s*=.*$', '' `
        -replace '(?m)^.*Import-Module\s+.*(core|ui)\.psm1.*$', ''
    [void]$installerFuncs.AppendLine("function global:Invoke-Installer_$($file.BaseName) {`n$code`n}`n")
}

$updaterRaw  = (Get-Content (Join-Path $modulesDir "updater.ps1") -Raw -Encoding UTF8) -replace '(?m)^.*Import-Module\s+.*(core|ui)\.psm1.*$', ''
$launcherRaw = ((Get-Content (Join-Path $modulesDir "launcher.ps1") -Raw -Encoding UTF8) `
    -replace '(?m)^.*Import-Module\s+.*(core|ui)\.psm1.*$', '') `
    -replace '&\s*\(Join-Path\s+\$PSScriptRoot\s+"updater\.ps1"\)', 'Invoke-PortableUpdater'

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine(@'
<# :
@echo off
chcp 65001 >nul
set "PORTABLE_DEV_ROOT=%~dp0"
if "%PORTABLE_DEV_ROOT:~-1%"=="\" set "PORTABLE_DEV_ROOT=%PORTABLE_DEV_ROOT:~0,-1%"
set "PORTABLE_DEV_FILE=%~f0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([ScriptBlock]::Create((Get-Content -LiteralPath $env:PORTABLE_DEV_FILE -Raw -Encoding UTF8)))"
exit /b %ERRORLEVEL%
#>

$ErrorActionPreference = "Stop"
$RootDir = $env:PORTABLE_DEV_ROOT
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
'@)
[void]$sb.AppendLine('$global:PortableAppConfig = ' + $toolsRaw)
[void]$sb.AppendLine('$global:PortableUISourceB64 = "' + $uiB64 + '"')
[void]$sb.AppendLine('New-Module -Name "PortableUI" -ScriptBlock ([ScriptBlock]::Create([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($global:PortableUISourceB64)))) | Import-Module -Force')
[void]$sb.AppendLine('$global:PortableCoreSourceB64 = "' + $coreB64 + '"')
[void]$sb.AppendLine('New-Module -Name "PortableCore" -ScriptBlock ([ScriptBlock]::Create([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($global:PortableCoreSourceB64)))) | Import-Module -Force')
[void]$sb.AppendLine($installerFuncs.ToString())
[void]$sb.AppendLine("function global:Invoke-PortableUpdater {`n$updaterRaw`n}")
[void]$sb.AppendLine($launcherRaw)

[System.IO.File]::WriteAllText($outPath, $sb.ToString(), (New-Object System.Text.UTF8Encoding $true))
Write-Status -Level "OK" -Message "打包完成：$outName ($([Math]::Round((Get-Item $outPath).Length / 1KB, 1)) KB)"