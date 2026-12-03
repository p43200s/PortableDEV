# ==============================================================================
# dev_build.ps1 - 單一執行檔 (Polyglot .bat) 純文字組裝打包工具
# ==============================================================================

param([string]$RootDir = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = "Stop"

$srcDir     = Join-Path $RootDir "_src"
$psdPath    = Join-Path $srcDir "sys_tools.psd1"
$psdRaw     = Get-Content -LiteralPath $psdPath -Raw -Encoding UTF8
$configData = Import-PowerShellDataFile -Path $psdPath

$verTag  = $configData.AppVer
$batName = "PortableDEV_$verTag.bat"
$batPath = Join-Path $RootDir $batName

Write-Host "[INFO] 正在組裝單一執行檔 ($batName)..." -ForegroundColor Cyan

$chunks = [System.Collections.Generic.List[string]]::new()

# 1. 注入全域設定檔快取，免除執行期讀取外部 sys_tools.psd1
$chunks.Add('$global:PortableAppConfig = ' + $psdRaw.Trim())

# 2. 按相依順序合併所有 .psm1 模組（移除 Export-ModuleMember 使其成為全域函式）
$moduleOrder = @(
    "sys_core.psm1",
    "ui_core.psm1",
    "ui_cursor_menu.psm1",
    "ui_multiselect_menu.psm1"
)

foreach ($modName in $moduleOrder) {
    $modPath = Join-Path $srcDir $modName
    if (-not (Test-Path $modPath)) {
        throw "找不到必要核心模組: $modPath"
    }
    $raw = Get-Content -LiteralPath $modPath -Raw -Encoding UTF8
    $raw = $raw -replace '(?m)^\s*Export-ModuleMember.*$', ''
    $chunks.Add("# --- $modName ---")
    $chunks.Add($raw.Trim())
}

# 3. 將所有 app_*.ps1 安裝腳本封裝為 Invoke-Installer_<名稱> 記憶體函式
$appFiles = Get-ChildItem -Path $srcDir -Filter "app_*.ps1" | Sort-Object Name
foreach ($appFile in $appFiles) {
    $shortName = $appFile.BaseName -replace '^app_', ''
    $raw       = Get-Content -LiteralPath $appFile.FullName -Raw -Encoding UTF8

    # 移除子腳本內部的 Import-Module 語句（單檔模式下函式已全部在全域記憶體中）
    $raw = $raw -replace '(?m)^\s*if\s*\(-not\s*\(Get-Module.*$', ''
    $raw = $raw -replace '(?m)^\s*Import-Module.*$', ''

    $chunks.Add("# --- $($appFile.Name) -> Invoke-Installer_$shortName ---")
    $chunks.Add("function global:Invoke-Installer_$shortName {`r`n$($raw.Trim())`r`n}")
}

# 4. 合併獨立功能腳本（sys_updater.ps1 直接注入全域函式；ui_updater.ps1 封裝為 Show-ToolUpdaterMenu）
$sysUpdaterPath = Join-Path $srcDir "sys_updater.ps1"
if (Test-Path $sysUpdaterPath) {
    $sysUpdaterRaw = Get-Content -LiteralPath $sysUpdaterPath -Raw -Encoding UTF8
    $sysUpdaterRaw = $sysUpdaterRaw -replace '(?s)# <DEV_ONLY_START>.*?# <DEV_ONLY_END>\r?\n?', ''
    $chunks.Add("# --- sys_updater.ps1 ---")
    $chunks.Add($sysUpdaterRaw.Trim())
}

$uiUpdaterPath = Join-Path $srcDir "ui_updater.ps1"
if (-not (Test-Path $uiUpdaterPath)) {
    throw "找不到工具管理中心腳本: $uiUpdaterPath"
}
$uiUpdaterRaw = Get-Content -LiteralPath $uiUpdaterPath -Raw -Encoding UTF8
$uiUpdaterRaw = $uiUpdaterRaw -replace '(?s)# <DEV_ONLY_START>.*?# <DEV_ONLY_END>\r?\n?', ''
$chunks.Add("# --- ui_updater.ps1 -> Show-ToolUpdaterMenu ---")
$chunks.Add("function global:Show-ToolUpdaterMenu {`r`n$($uiUpdaterRaw.Trim())`r`n}")

# 5. 放入主進入點 ui_launcher.ps1，將呼叫外部 ui_updater.ps1 替換為記憶體函式呼叫
$launcherRaw = Get-Content -LiteralPath (Join-Path $srcDir "ui_launcher.ps1") -Raw -Encoding UTF8
$launcherRaw = $launcherRaw -replace '(?s)# <DEV_ONLY_START>.*?# <DEV_ONLY_END>\r?\n?', ''
$launcherRaw = $launcherRaw -replace '&\s*\(Join-Path\s+\$PSScriptRoot\s+"ui_updater\.ps1"\)', 'Show-ToolUpdaterMenu'
$chunks.Add("# --- ui_launcher.ps1 ---")
$chunks.Add($launcherRaw.Trim())

$coreBody = $chunks -join "`r`n`r`n"

# 6. 輸出 Polyglot 單一執行檔（無 BOM UTF-8，確保 cmd.exe 正確解析首行）
$batHeader = @'
<# :
@echo off
chcp 65001 >nul
set "PORTABLE_DEV_ROOT=%~dp0"
if "%PORTABLE_DEV_ROOT:~-1%"=="\" set "PORTABLE_DEV_ROOT=%PORTABLE_DEV_ROOT:~0,-1%"
set "PORTABLE_DEV_FILE=%~f0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { & ([ScriptBlock]::Create((Get-Content -LiteralPath $env:PORTABLE_DEV_FILE -Raw -Encoding UTF8))) } catch { Write-Host \"`n[FATAL ERROR] $($_.Exception.Message)\" -ForegroundColor Red; Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray; Read-Host '按 Enter 結束' }"
exit /b %ERRORLEVEL%
#>
'@

[System.IO.File]::WriteAllText($batPath, "$batHeader`r`n`r`n$coreBody`r`n", (New-Object System.Text.UTF8Encoding $false))

$sizeKB = [Math]::Round((Get-Item -LiteralPath $batPath).Length / 1KB, 1)
Write-Host "[SUCCESS] 打包完成：$batName ($sizeKB KB)" -ForegroundColor Green