# ==============================================================================
# dev_build.ps1 - 單一執行檔 (Polyglot .bat) 純文字組裝打包工具
# ==============================================================================

param([string]$RootDir = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = "Stop"

$srcDir     = Join-Path $RootDir "_src"
$psdPath    = Join-Path $srcDir "sys_config.psd1"
$psdRaw     = Get-Content -LiteralPath $psdPath -Raw -Encoding UTF8
# 以 UTF-8 文字解析 psd1（不依賴 BOM，避免 PowerShell 5.1 以 Big5 誤讀中文字串）
$psdAst     = [System.Management.Automation.Language.Parser]::ParseInput($psdRaw, [ref]$null, [ref]$null)
$configData = $psdAst.Find({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $false).SafeGetValue()

$verTag  = $configData.AppVer
$batName = "PortableDEV_$verTag.bat"
$batPath = Join-Path $RootDir $batName

Write-Host "[INFO] 正在組裝單一執行檔 ($batName)..." -ForegroundColor Cyan

$chunks = [System.Collections.Generic.List[string]]::new()

# 1. 注入全域設定檔快取，免除執行期讀取外部 sys_config.psd1
$chunks.Add('$global:PortableAppConfig = ' + $psdRaw.Trim())

# 2. 按相依順序合併核心 .psm1 模組（移除 Export-ModuleMember 使其成為全域函式）
$moduleOrder = @(
    "ui_toolkit.psm1",
    "sys_core.psm1"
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

# 3. 將保留的客製 app_*.ps1 安裝腳本封裝為 Invoke-App_<名稱> 記憶體函式
$appFiles = Get-ChildItem -Path $srcDir -Filter "app_*.ps1" | Sort-Object Name
foreach ($appFile in $appFiles) {
    $shortName = $appFile.BaseName -replace '^app_', ''
    $raw       = Get-Content -LiteralPath $appFile.FullName -Raw -Encoding UTF8

    $chunks.Add("# --- $($appFile.Name) -> Invoke-App_$shortName ---")
    $chunks.Add("function global:Invoke-App_$shortName {`r`n$($raw.Trim())`r`n}")
}

# 4. 將統一執行期服務 svc_runtime.ps1 封裝為 Invoke-SvcRuntime 記憶體函式
$svcPath = Join-Path $srcDir "svc_runtime.ps1"
if (-not (Test-Path $svcPath)) {
    throw "找不到執行期環境服務腳本: $svcPath"
}
$svcRaw = Get-Content -LiteralPath $svcPath -Raw -Encoding UTF8
$chunks.Add("# --- svc_runtime.ps1 -> Invoke-SvcRuntime ---")
$chunks.Add("function global:Invoke-SvcRuntime {`r`n$($svcRaw.Trim())`r`n}")

# 4b. 合併 llama-server 生命週期函式庫 svc_ai_runtime.ps1（原為 dot-source，函式皆已宣告為 global:）
$svcAiPath = Join-Path $srcDir "svc_ai_runtime.ps1"
if (-not (Test-Path $svcAiPath)) {
    throw "找不到 AI 執行期服務腳本: $svcAiPath"
}
$svcAiRaw = Get-Content -LiteralPath $svcAiPath -Raw -Encoding UTF8
$chunks.Add("# --- svc_ai_runtime.ps1 ---")
$chunks.Add($svcAiRaw.Trim())

# 4c. 合併 Claude Code 整合服務 svc_claude.ps1（函式皆已宣告為 global:）
$svcClaudePath = Join-Path $srcDir "svc_claude.ps1"
if (-not (Test-Path $svcClaudePath)) {
    throw "找不到 Claude 整合服務腳本: $svcClaudePath"
}
$chunks.Add("# --- svc_claude.ps1 ---")
$chunks.Add((Get-Content -LiteralPath $svcClaudePath -Raw -Encoding UTF8).Trim())

# 4d. 合併 Git 認證與 GitHub 帳號管理服務 svc_git.ps1（函式皆已宣告為 global:）
$svcGitPath = Join-Path $srcDir "svc_git.ps1"
if (-not (Test-Path $svcGitPath)) {
    throw "找不到 Git 帳號管理服務腳本: $svcGitPath"
}
$chunks.Add("# --- svc_git.ps1 ---")
$chunks.Add((Get-Content -LiteralPath $svcGitPath -Raw -Encoding UTF8).Trim())

# 5. 合併獨立功能腳本（sys_updater.ps1 直接注入全域函式；ui_tool_manager.ps1 封裝為 Show-ToolManagerMenu）
$sysUpdaterPath = Join-Path $srcDir "sys_updater.ps1"
if (Test-Path $sysUpdaterPath) {
    $sysUpdaterRaw = Get-Content -LiteralPath $sysUpdaterPath -Raw -Encoding UTF8
    $chunks.Add("# --- sys_updater.ps1 ---")
    $chunks.Add($sysUpdaterRaw.Trim())
}

$uiToolMgrPath = Join-Path $srcDir "ui_tool_manager.ps1"
if (-not (Test-Path $uiToolMgrPath)) {
    throw "找不到工具管理中心腳本: $uiToolMgrPath"
}
$uiToolMgrRaw = Get-Content -LiteralPath $uiToolMgrPath -Raw -Encoding UTF8
$chunks.Add("# --- ui_tool_manager.ps1 -> Show-ToolManagerMenu ---")
$chunks.Add("function global:Show-ToolManagerMenu {`r`n$($uiToolMgrRaw.Trim())`r`n}")

$toolMgrCallPattern = '&\s*\(Join-Path\s+\$PSScriptRoot\s+"ui_tool_manager\.ps1"\)'

# 5b. 將本地端 AI 管理中心 ui_ai_manager.ps1 封裝為 Show-AiManagerMenu（其內部跳轉 [U] 亦改為記憶體函式）
$uiAiPath = Join-Path $srcDir "ui_ai_manager.ps1"
if (-not (Test-Path $uiAiPath)) {
    throw "找不到本地端 AI 管理中心腳本: $uiAiPath"
}
$uiAiRaw = Get-Content -LiteralPath $uiAiPath -Raw -Encoding UTF8
$uiAiRaw = $uiAiRaw -replace $toolMgrCallPattern, 'Show-ToolManagerMenu'
$chunks.Add("# --- ui_ai_manager.ps1 -> Show-AiManagerMenu ---")
$chunks.Add("function global:Show-AiManagerMenu {`r`n$($uiAiRaw.Trim())`r`n}")

# 6. 放入主進入點 ui_launcher.ps1，將呼叫外部 ui_tool_manager.ps1 / ui_ai_manager.ps1 替換為記憶體函式呼叫
$launcherRaw = Get-Content -LiteralPath (Join-Path $srcDir "ui_launcher.ps1") -Raw -Encoding UTF8
$launcherRaw = $launcherRaw -replace '(?s)# <DEV_ONLY_START>.*?# <DEV_ONLY_END>\r?\n?', ''
$launcherRaw = $launcherRaw -replace $toolMgrCallPattern, 'Show-ToolManagerMenu'
$launcherRaw = $launcherRaw -replace '&\s*\(Join-Path\s+\$PSScriptRoot\s+"ui_ai_manager\.ps1"\)', 'Show-AiManagerMenu'
$chunks.Add("# --- ui_launcher.ps1 ---")
$chunks.Add($launcherRaw.Trim())

$coreBody = $chunks -join "`r`n`r`n"

# 6b. 封裝後自我檢查：語法剖析 + 未經 Get-Command 防護的外部腳本路徑呼叫（單檔模式下 $PSScriptRoot 為空）
$parseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($coreBody, [ref]$null, [ref]$parseErrors)
if ($parseErrors.Count -gt 0) {
    throw "封裝內容語法剖析失敗：$($parseErrors[0].Message)（第 $($parseErrors[0].Extent.StartLineNumber) 行）"
}
$leftoverCalls = @([regex]::Matches($coreBody, '&\s*\(Join-Path\s+\$PSScriptRoot\s+"(?!svc_runtime\.ps1")[^"]+\.ps1"\)') | ForEach-Object { $_.Value } | Select-Object -Unique)
if ($leftoverCalls.Count -gt 0) {
    throw "封裝內容仍有外部腳本呼叫未轉為記憶體函式：$($leftoverCalls -join '；')"
}

# 7. 輸出 Polyglot 單一執行檔（無 BOM UTF-8，確保 cmd.exe 正確解析首行）
$batHeader = @'
<# :
@echo off
chcp 65001 >nul
set "PORTABLE_DEV_ROOT=%~dp0"
if "%PORTABLE_DEV_ROOT:~-1%"=="\" set "PORTABLE_DEV_ROOT=%PORTABLE_DEV_ROOT:~0,-1%"
set "PORTABLE_DEV_FILE=%~f0"
set "PORTABLE_DEV_ARGS=%*"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { & ([ScriptBlock]::Create((Get-Content -LiteralPath $env:PORTABLE_DEV_FILE -Raw -Encoding UTF8))) } catch { Write-Host \"`n[FATAL ERROR] $($_.Exception.Message)\" -ForegroundColor Red; Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray; Read-Host '按 Enter 結束' }"
exit /b %ERRORLEVEL%
#>
'@

# cmd.exe 解析 LF-only 的批次檔會錯位吃掉每行開頭字元；here-string 會沿用本 .ps1 的換行格式，
# 因此輸出前一律正規化為 CRLF，不受原始檔換行設定（git autocrlf / 編輯器）影響
$batContent = "$batHeader`r`n`r`n$coreBody`r`n" -replace '\r?\n', "`r`n"
[System.IO.File]::WriteAllText($batPath, $batContent, (New-Object System.Text.UTF8Encoding $false))

$sizeKB = [Math]::Round((Get-Item -LiteralPath $batPath).Length / 1KB, 1)
Write-Host "[SUCCESS] 打包完成：$batName ($sizeKB KB)" -ForegroundColor Green