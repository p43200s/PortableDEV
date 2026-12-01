$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
$srcDir  = $PSScriptRoot

Import-Module (Join-Path $srcDir "ui_menu.psm1") -Force
Import-Module (Join-Path $srcDir "sys_core.psm1") -Force

$verTag  = (Get-AppConfig -RootDir $RootDir).AppVer
$outName = "PortableDEV_$verTag.bat"
$outPath = Join-Path $RootDir $outName

$toolsRaw = Get-Content (Join-Path $srcDir "sys_tools.psd1") -Raw -Encoding UTF8

$uiRaw = (Get-Content (Join-Path $srcDir "ui_menu.psm1") -Raw -Encoding UTF8) -replace '(?m)^\s*Export-ModuleMember.*$', ''
$uiB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($uiRaw))

$coreRaw = (Get-Content (Join-Path $srcDir "sys_core.psm1") -Raw -Encoding UTF8) -replace '(?m)^\s*Export-ModuleMember.*$', ''
$coreB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($coreRaw))

$installerFuncs = New-Object System.Text.StringBuilder
foreach ($file in (Get-ChildItem $srcDir -Filter "app_*.ps1" | Sort-Object Name)) {
    $toolShortName = $file.BaseName -replace '^app_', ''
    $code = (Get-Content $file.FullName -Raw -Encoding UTF8) `
        -replace '(?m)^\s*\$modRoot\s*=.*$', '' `
        -replace '(?m)^.*Import-Module\s+.*(sys_core|ui_menu|core|ui)\.psm1.*$', ''
    [void]$installerFuncs.AppendLine("function global:Invoke-Installer_$toolShortName {`n$code`n}`n")
}

$updaterRaw = ((Get-Content (Join-Path $srcDir "ui_updater.ps1") -Raw -Encoding UTF8) `
    -replace '(?m)^.*Import-Module\s+.*(sys_core|ui_menu|core|ui)\.psm1.*$', '') `
    -replace 'Join-Path\s+\$PSScriptRoot\s+"app_\$scriptName\.ps1"', 'Join-Path $RootDir "_src\app_$scriptName.ps1"'

$launcherRaw = ((Get-Content (Join-Path $srcDir "ui_launcher.ps1") -Raw -Encoding UTF8) `
    -replace '(?m)^.*Import-Module\s+.*(sys_core|ui_menu|core|ui)\.psm1.*$', '') `
    -replace '&\s*\(Join-Path\s+\$PSScriptRoot\s+"ui_updater\.ps1"\)', 'Invoke-PortableUpdater'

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
[void]$sb.AppendLine('New-Module -Name "ui_menu" -ScriptBlock ([ScriptBlock]::Create([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($global:PortableUISourceB64)))) | Import-Module -Force')
[void]$sb.AppendLine('$global:PortableCoreSourceB64 = "' + $coreB64 + '"')
[void]$sb.AppendLine('New-Module -Name "sys_core" -ScriptBlock ([ScriptBlock]::Create([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($global:PortableCoreSourceB64)))) | Import-Module -Force')
[void]$sb.AppendLine($installerFuncs.ToString())
[void]$sb.AppendLine("function global:Invoke-PortableUpdater {`n$updaterRaw`n}")
[void]$sb.AppendLine($launcherRaw)

# 統一轉換為 Windows 標準 CRLF 換行，並以無 BOM 的 UTF-8 寫入 $outPath
$finalBatContent = $sb.ToString() -replace "`r?`n", "`r`n"
$utf8NoBom       = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($outPath, $finalBatContent, $utf8NoBom)

Write-Status -Level "OK" -Message "打包完成：$outName ($([Math]::Round((Get-Item $outPath).Length / 1KB, 1)) KB)"