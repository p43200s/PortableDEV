# ==============================================================================
# svc_claude.ps1 - Claude Code 整合服務（工作階段啟動、Remote Control、開機自動啟動、獨立捷徑、本機協作 Skill）
# 函式皆宣告為 global:，開發模式由 ui_launcher.ps1 dot-source，單檔模式由 dev_build.ps1 直接合併
# ==============================================================================

$global:PortableClaudeDevTools = @("git", "jdk25", "uv", "rust", "nodejs", "llamacpp", "agy", "codex", "claude", "opencode")
$global:PortableClaudeSkillVersion = "2"

# ==============================================================================
# 設定（data\launcher.json）
# ==============================================================================

function global:Get-LauncherSettings {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $raw = Read-JsonData -Path (Join-Path $RootDir "data\launcher.json")
    return @{
        ClaudeAutoLlama = [bool]$raw["ClaudeAutoLlama"]
        MouseEnabled    = if ($raw.ContainsKey("MouseEnabled")) { [bool]$raw["MouseEnabled"] } else { $true }
    }
}

function global:Set-LauncherSetting {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$Name, $Value)
    $path = Join-Path $RootDir "data\launcher.json"
    $raw  = Read-JsonData -Path $path
    $raw[$Name] = $Value
    Write-JsonData -Path $path -Data $raw -Depth 3
}

# ==============================================================================
# 主機 Shell 資料夾與捷徑
# ------------------------------------------------------------------------------
# 沙盒會改寫 USERPROFILE / APPDATA，而 [Environment]::GetFolderPath('Desktop') 會以「本程序」的環境變數展開
# 登錄檔中的 %USERPROFILE%，因此改為讀取原始 REG_EXPAND_SZ 值，再以主機真實路徑展開
# ==============================================================================

function global:Get-HostShellFolder {
    param([ValidateSet("Desktop", "Startup", "AppData")][string]$Name)
    $hostProfile = [Environment]::GetFolderPath("UserProfile")   # 由權杖取得，不受環境變數影響
    $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders"
    try {
        $item = Get-Item -LiteralPath $key -ErrorAction Stop
        # 不分大小寫的純文字取代（路徑可能含空白或 $，不可當作 regex 取代字串）
        $sub = { param([string]$s, [string]$token, [string]$value) [regex]::Replace($s, [regex]::Escape($token), { param($m) $value }.GetNewClosure(), "IgnoreCase") }
        $expand = {
            param([string]$v)
            if (-not $v) { return $null }
            $v = & $sub $v '%USERPROFILE%' $hostProfile
            if ($v -match '%APPDATA%') {
                $app = & $sub ([string]$item.GetValue("AppData", "", "DoNotExpandEnvironmentNames")) '%USERPROFILE%' $hostProfile
                if (-not $app) { $app = Join-Path $hostProfile "AppData\Roaming" }
                $v = & $sub $v '%APPDATA%' $app
            }
            return [Environment]::ExpandEnvironmentVariables($v)
        }
        $path = & $expand ([string]$item.GetValue($Name, "", "DoNotExpandEnvironmentNames"))
        if ($path) { return $path }
    } catch {}
    switch ($Name) {
        "Desktop" { return (Join-Path $hostProfile "Desktop") }
        "AppData" { return (Join-Path $hostProfile "AppData\Roaming") }
        "Startup" { return (Join-Path $hostProfile "AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup") }
    }
}

# 捷徑啟動目標：單檔模式為目前執行中的 PortableDEV_x.y.z.bat，開發模式為 start.bat
function global:Get-LauncherEntryPath {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    if ($env:PORTABLE_DEV_FILE -and (Test-Path -LiteralPath $env:PORTABLE_DEV_FILE)) { return [string]$env:PORTABLE_DEV_FILE }
    return (Join-Path $RootDir "start.bat")
}

function global:New-PortableShortcut {
    param([string]$Path, [string]$Arguments, [string]$Description, [int]$WindowStyle = 1, [string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $shell = New-Object -ComObject WScript.Shell
    try {
        $lnk = $shell.CreateShortcut($Path)
        $lnk.TargetPath       = Get-LauncherEntryPath -RootDir $RootDir
        $lnk.Arguments        = $Arguments
        $lnk.WorkingDirectory = $RootDir
        $lnk.Description      = $Description
        $lnk.WindowStyle      = $WindowStyle
        $icon = Join-Path $RootDir "apps\ClaudeCode\claude.exe"
        if (Test-Path -LiteralPath $icon) { $lnk.IconLocation = "$icon,0" }
        $lnk.Save()
    } finally {
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
    }
}

function global:Get-ClaudeShortcutSpecs {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $desktop = Get-HostShellFolder -Name Desktop
    return @(
        @{ Kind = "Root";    Path = (Join-Path $RootDir "Claude Code RC.lnk");     Args = "--claude-rc"; Style = 1; Desc = "PortableDEV：Claude Code Remote Control" }
        @{ Kind = "Root";    Path = (Join-Path $RootDir "Claude Code.lnk");        Args = "--claude";    Style = 1; Desc = "PortableDEV：Claude Code（workspace）" }
        @{ Kind = "Desktop"; Path = (Join-Path $desktop "Claude Code RC.lnk");     Args = "--claude-rc"; Style = 1; Desc = "PortableDEV：Claude Code Remote Control" }
        @{ Kind = "Desktop"; Path = (Join-Path $desktop "Claude Code.lnk");        Args = "--claude";    Style = 1; Desc = "PortableDEV：Claude Code（workspace）" }
        @{ Kind = "Startup"; Path = (Join-Path (Get-HostShellFolder -Name Startup) "PortableDEV Claude RC.lnk"); Args = "--claude-rc"; Style = 7; Desc = "PortableDEV：開機自動啟動 Claude Code Remote Control" }
    )
}

# 捷徑自我修復：bat 檔名帶版本號，升級後把「同一根目錄下舊版 PortableDEV_*.bat」的捷徑改指向目前版本
function global:Repair-ClaudeShortcuts {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $current = Get-LauncherEntryPath -RootDir $RootDir
    if ($current -notmatch '\\PortableDEV_[^\\]+\.bat$') { return }
    $shell = $null
    try {
        foreach ($spec in (Get-ClaudeShortcutSpecs -RootDir $RootDir)) {
            if (-not (Test-Path -LiteralPath $spec.Path)) { continue }
            if (-not $shell) { $shell = New-Object -ComObject WScript.Shell }
            $lnk    = $shell.CreateShortcut($spec.Path)
            $target = [string]$lnk.TargetPath
            $sameRoot = (Split-Path -Parent $target) -ieq $RootDir.TrimEnd('\')
            if ($sameRoot -and $target -match '\\PortableDEV_[^\\]+\.bat$' -and $target -ine $current) {
                $lnk.TargetPath = $current
                $lnk.Save()
            }
        }
    } catch {
    } finally {
        if ($shell) { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
    }
}

function global:Test-ClaudeAutostart {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $spec = Get-ClaudeShortcutSpecs -RootDir $RootDir | Where-Object { $_.Kind -eq "Startup" }
    return (Test-Path -LiteralPath $spec.Path)
}

function global:Set-ClaudeAutostart {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [bool]$Enabled)
    $spec = Get-ClaudeShortcutSpecs -RootDir $RootDir | Where-Object { $_.Kind -eq "Startup" }
    if ($Enabled) {
        New-PortableShortcut -Path $spec.Path -Arguments $spec.Args -Description $spec.Desc -WindowStyle $spec.Style -RootDir $RootDir
    } elseif (Test-Path -LiteralPath $spec.Path) {
        Remove-Item -LiteralPath $spec.Path -Force
    }
    return $spec.Path
}

# ==============================================================================
# 本機協作 Skill（data\.claude\skills\local-coder）
# ==============================================================================

function global:Get-LocalCoderSkillFiles {
    $skill = @'
---
name: local-coder
description: 把規格明確的寫碼工作（新函式、樣板程式、單元測試、機械式重構）委派給本機 llama.cpp 模型，經由 OpenCode 執行，再由 Claude 審查與除錯。當使用者要求「用本機模型寫」、「交給 local / Qwen」，或任務是大量、低風險、可清楚驗收的程式碼產出時使用。
---

# local-coder：Claude 規劃、本機模型寫碼

PortableDEV 的分工：**Claude 負責規劃、整合、審查與除錯；本機模型（llama.cpp，經由 OpenCode）負責產出程式碼。**
目的是把大量、重複性的寫碼工作交給免費的本機模型，Claude 的額度留給判斷與除錯。

## 什麼時候委派

適合：
- 規格已經清楚的新函式、類別、CLI 子命令、資料轉換
- 樣板程式、設定檔、單元測試、文件字串
- 機械式重構（改名、搬移、套用同一模式到多個檔案）

不要委派：
- 架構決策、跨多個模組的設計、需要理解大量隱含背景的修改
- 金鑰、憑證、權限、安全相關的程式碼
- 除錯本身（定位問題由 Claude 做；修正若很明確可以委派）

## 流程

1. **規劃**：先讀相關程式碼，決定要改哪些檔案、介面長怎樣、怎麼驗收。
2. **寫規格檔**：在專案目錄外（例如 `$TEMP`）寫一份 Markdown 規格，內容包含：
   - 目標與背景（一段話）
   - 要建立 / 修改的檔案路徑
   - 函式簽章、資料結構、錯誤處理方式
   - 程式碼風格要求（沿用專案既有慣例）
   - 驗收條件（要通過的測試或指令）
3. **委派**（在專案根目錄執行）：
   ```bash
   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME/.claude/skills/local-coder/delegate.ps1" -SpecFile "<規格檔路徑>"
   ```
   - 第一次修正後需要再交代：加上 `-Continue`，沿用同一個 OpenCode 工作階段。
   - 結束代碼 2 = 本機模型未啟動：請使用者回 PortableDEV 主選單按 `[L]` 啟動 Llama，或在 `[5] Claude Code` 選單開啟「啟動時一併啟動 Llama」。**不要**自行啟動 llama-server。
4. **審查**：腳本最後會印出 `git status --short` 與 `git diff --stat`。修改過的檔案用 `git diff` 逐檔看，新增的檔案（`??`）直接讀檔審查；再自己執行一次驗收指令（測試、建置、lint），不要只相信本機模型的回報。
5. **收尾**：小問題直接自己修；問題較多時，把錯誤輸出寫進新的規格檔並用 `-Continue` 再委派一次。最多來回兩次，仍不行就由 Claude 自己完成。
6. 回報使用者時，說明哪些部分由本機模型產出、Claude 改了什麼。

## 注意

- 本機模型的上下文有限（依 PortableDEV「硬體參數檔位」而定，通常 64K～128K），規格要精簡、只附必要檔案。
- 委派前確認工作目錄有 git，才能用 `git diff` 審查；沒有 git 時先請使用者同意 `git init`。
- 本機模型可能幻想不存在的 API，審查時特別注意 import 與函式呼叫。
'@

    $delegate = @'
# local-coder 委派腳本：讀取 PortableDEV 的 llama 執行期狀態，確認服務在線後以 OpenCode 非互動模式執行規格
param(
    [Parameter(Mandatory)][string]$SpecFile,
    [string]$Dir = (Get-Location).Path,
    [switch]$Continue
)
$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$root = $env:PORTABLE_DEV_ROOT
if (-not $root) { $root = (Resolve-Path (Join-Path $PSScriptRoot "..\..\..\..")).Path }   # data\.claude\skills\local-coder → 根目錄

if (-not (Test-Path -LiteralPath $SpecFile)) { Write-Output "SPEC_NOT_FOUND: $SpecFile"; exit 1 }
$SpecFile = (Resolve-Path -LiteralPath $SpecFile).Path

$rtFile = Join-Path $root "data\llama_runtime.json"
if (-not (Test-Path -LiteralPath $rtFile)) { Write-Output "LOCAL_LLM_OFFLINE: llama-server 未啟動（找不到 $rtFile）"; exit 2 }
$rt = Get-Content -LiteralPath $rtFile -Raw -Encoding UTF8 | ConvertFrom-Json
$hostName = if ($rt.Host -in "0.0.0.0", "", $null) { "127.0.0.1" } else { $rt.Host }
try {
    $null = Invoke-WebRequest -Uri "http://$($hostName):$($rt.ActualPort)/health" -UseBasicParsing -TimeoutSec 3
} catch {
    Write-Output "LOCAL_LLM_OFFLINE: llama-server 沒有回應（http://$($hostName):$($rt.ActualPort)/health）"
    exit 2
}

$oc = Get-Command "opencode" -ErrorAction SilentlyContinue
$ocExe = if ($oc) { $oc.Source } else { Join-Path $root "apps\OpenCode\opencode.exe" }
if (-not (Test-Path -LiteralPath $ocExe)) { Write-Output "OPENCODE_NOT_FOUND: 請在 PortableDEV [U] 工具管理中心安裝並啟用 OpenCode"; exit 3 }

$model = "llamacpp/$($rt.ModelId)"
$ocArgs = @("run", "--auto", "--title", "local-coder", "-m", $model, "-f", $SpecFile)
if ($Continue) { $ocArgs += "--continue" } else { $ocArgs += "--archived" }
$ocArgs += "依照附件規格完成實作。只修改規格列出的檔案；完成後用條列簡述每個檔案的變更與尚未完成的部分。"

Write-Output "== local-coder: $model @ $Dir =="
Push-Location -LiteralPath $Dir
try {
    & $ocExe @ocArgs
    $code = $LASTEXITCODE
    Write-Output ""
    Write-Output "== opencode 結束代碼 $code =="
    if (Get-Command git -ErrorAction SilentlyContinue) {
        $inRepo = (& git rev-parse --is-inside-work-tree 2>$null) -eq "true"
        if ($inRepo) {
            Write-Output "== git status --short =="
            & git status --short
            Write-Output "== git diff --stat =="
            & git diff --stat
        }
    }
    exit $code
} finally {
    Pop-Location
}
'@
    return [ordered]@{ "SKILL.md" = $skill; "delegate.ps1" = $delegate }
}

function global:Get-TextSha256 {
    param([string]$Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))) -replace '-', '') }
    finally { $sha.Dispose() }
}

# 安裝 / 更新 Skill：只覆蓋「使用者未修改過」的檔案（以上次寫入時的雜湊比對）；-Force 一律覆蓋
# 回傳 @{ Written = @(...); Kept = @(...) }
function global:Install-LocalCoderSkill {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [switch]$Force)
    $dir      = Join-Path $RootDir "data\.claude\skills\local-coder"
    $metaPath = Join-Path $dir ".portabledev.json"
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    $meta   = Read-JsonData -Path $metaPath
    $hashes = @{}
    if ($meta["Hashes"]) { foreach ($p in $meta["Hashes"].PSObject.Properties) { $hashes[$p.Name] = [string]$p.Value } }
    if (-not $Force -and [string]$meta["Version"] -eq $global:PortableClaudeSkillVersion -and
        @((Get-LocalCoderSkillFiles).Keys | Where-Object { -not (Test-Path -LiteralPath (Join-Path $dir $_)) }).Count -eq 0) {
        return @{ Written = @(); Kept = @() }
    }

    $written = @(); $kept = @()
    $bom = New-Object System.Text.UTF8Encoding $true
    $files = Get-LocalCoderSkillFiles
    foreach ($name in $files.Keys) {
        $path    = Join-Path $dir $name
        $content = $files[$name] -replace '\r?\n', "`r`n"
        if ((Test-Path -LiteralPath $path) -and -not $Force) {
            $diskHash = Get-TextSha256 ([System.IO.File]::ReadAllText($path))
            if (-not $hashes.ContainsKey($name) -or $hashes[$name] -ne $diskHash) { $kept += $name; continue }
        }
        # .ps1 需 BOM 讓 PowerShell 5.1 正確讀取中文；SKILL.md 不加 BOM 以免干擾 frontmatter 解析
        if ($name -like "*.ps1") { [System.IO.File]::WriteAllText($path, $content, $bom) }
        else { [System.IO.File]::WriteAllText($path, $content, (New-Object System.Text.UTF8Encoding $false)) }
        $hashes[$name] = Get-TextSha256 ([System.IO.File]::ReadAllText($path))
        $written += $name
    }
    Write-JsonData -Path $metaPath -Data @{ Version = $global:PortableClaudeSkillVersion; Hashes = [PSCustomObject]$hashes } -Depth 4
    return @{ Written = $written; Kept = $kept }
}

# ==============================================================================
# 工作階段啟動（主選單 [5] 與命令列 --claude / --claude-rc 共用）
# ==============================================================================

function global:Start-ClaudeSession {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [ValidateSet("code", "rc")][string]$Mode = "code", [switch]$Direct)

    $title = if ($Mode -eq "rc") { "Claude Code Remote Control" } else { "Claude Code" }
    Show-Screen -Subtitle $title -RootDir $RootDir

    try {
        $mounted = @(Mount-PortableProfile -RootDir $RootDir -ToolKeys $global:PortableClaudeDevTools -RequiredTools @("claude"))
    } catch {
        Write-Status -Level "WARN" -Message $_.Exception.Message
        Wait-UserPause
        return
    }

    try { [void](Install-LocalCoderSkill -RootDir $RootDir) } catch {
        Write-Status -Level "WARN" -Message "本機協作 Skill 安裝失敗：$($_.Exception.Message)"
    }

    # 視設定一併啟動本機模型（失敗不影響 Claude Code 本身）
    $settings = Get-LauncherSettings -RootDir $RootDir
    if ($settings.ClaudeAutoLlama -and $mounted -contains "llamacpp" -and -not (Test-LlamaServerRunning -RootDir $RootDir)) {
        try { [void](Start-LlamaServerBackground -RootDir $RootDir) } catch {
            Write-Status -Level "WARN" -Message "Llama 啟動失敗（Claude Code 仍可使用，只是無法委派本機模型）：$($_.Exception.Message)"
        }
    }

    $llama = Get-LlamaRuntimeInfo -RootDir $RootDir -NoCache
    if ($llama) {
        Write-Status -Level "OK" -Message "本機模型在線：$($llama.ModelId)（$($llama.Url)/v1），可透過 local-coder skill 委派寫碼"
        if ($Direct) { Write-Host "  請保持此視窗開啟；Claude 結束時會一併停止 Llama 並釋放 VRAM。" -ForegroundColor Yellow }
        else { Write-Host "  Llama 會持續運行到你在主選單按 [L] 停止或離開 PortableDEV。" -ForegroundColor Yellow }
    } else {
        Write-Status -Level "INFO" -Message "本機模型未啟動：Claude Code 照常可用；需要委派寫碼時請先啟動 Llama。"
    }

    $wsDir = Join-Path $RootDir "workspace"
    Set-Location $wsDir
    $Host.UI.RawUI.WindowTitle = $title
    Write-Status -Level "INFO" -Message "工作目錄：$wsDir`n"

    # 不可用 & claude：主選單以 $out = & $Action 收集輸出，claude 的 stdout 會被導向管線，
    # Claude Code 偵測到 stdout 非 TTY 即改走 --print 模式而報錯（直接模式不經選單所以正常）。
    # Start-Process -NoNewWindow 讓子程序直接繼承主控台，與 [1] CMD / [2] PowerShell 的做法相同
    $claudeExe = (Get-Command claude -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $spArgs = @{ FilePath = $claudeExe; WorkingDirectory = $wsDir; NoNewWindow = $true; Wait = $true; PassThru = $true }
    if ($Mode -eq "rc") { $spArgs.ArgumentList = "rc" }
    $proc = Start-Process @spArgs
    $code = $proc.ExitCode

    if ($code -ne 0) {
        Write-Host ""
        Write-Status -Level "WARN" -Message "claude 結束（代碼 $code）"
        Wait-UserPause
    }
}

# ==============================================================================
# Claude Code 選單
# ==============================================================================

function global:Show-ClaudeMenu {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)

    $items = {
        $auto     = Test-ClaudeAutostart -RootDir $RootDir
        $settings = Get-LauncherSettings -RootDir $RootDir
        @(
            @{ Key = "1"; Label = "啟動 Claude Code"
               Desc = "在 workspace 資料夾啟動 Claude Code；可用 local-coder skill 把寫碼工作委派給本機模型"
               Action = { Start-ClaudeSession -RootDir $RootDir -Mode code } }
            @{ Key = "2"; Label = "啟動 Remote Control"
               Desc = "在 workspace 執行 claude rc，從手機或網頁遠端操作這台電腦上的 Claude Code"
               Action = { Start-ClaudeSession -RootDir $RootDir -Mode rc } }
            @{ Separator = $true }
            @{ Key = "3"; Label = "開機自動啟動 Remote Control：$(if ($auto) { '已開啟' } else { '未開啟' })"
               Desc = "切換開機自動啟動（會在主機「啟動」資料夾建立或移除一個捷徑，視窗以最小化開啟）"
               Action = { Invoke-ClaudeAutostartToggle -RootDir $RootDir } }
            @{ Key = "4"; Label = "建立獨立啟動捷徑"
               Desc = "在 PortableDEV 根目錄建立「Claude Code」與「Claude Code RC」捷徑，可選擇是否也放到主機桌面"
               Action = { Invoke-ClaudeShortcutCreate -RootDir $RootDir } }
            @{ Key = "5"; Label = "啟動時一併啟動 Llama：$(if ($settings.ClaudeAutoLlama) { '開' } else { '關' })"
               Desc = "開啟後，啟動 Claude Code / Remote Control 時會自動載入目前啟用的本機模型（佔用 VRAM）"
               Action = { Set-LauncherSetting -RootDir $RootDir -Name "ClaudeAutoLlama" -Value (-not (Get-LauncherSettings -RootDir $RootDir).ClaudeAutoLlama) } }
            @{ Key = "6"; Label = "重新安裝本機協作 Skill"
               Desc = "覆寫 data\.claude\skills\local-coder（SKILL.md 與 delegate.ps1）為內建版本"
               Action = { Invoke-LocalCoderReinstall -RootDir $RootDir } }
        )
    }

    Invoke-InteractiveMenu -Subtitle "Claude Code" -RootDir $RootDir -ItemsProvider $items `
        -Buttons @(New-ExitButton) `
        -Header {
            $installed = Test-ToolEnabled -RootDir $RootDir -ToolKey "claude"
            $cfg       = Get-ModelsConfig -RootDir $RootDir
            $active    = @($cfg.Models | Where-Object { $_.Id -eq $cfg.ActiveModelId }) | Select-Object -First 1
            $dash      = Get-LlamaDashboardInfo -RootDir $RootDir
            $skillOk   = Test-Path -LiteralPath (Join-Path $RootDir "data\.claude\skills\local-coder\SKILL.md")
            Write-InfoLine -Label "Claude Code" -Value $(if ($installed) { "已安裝並啟用" } else { "未安裝或已停用（請至 [U] 工具管理中心）" }) -Color $(if ($installed) { "Green" } else { "Yellow" })
            Write-InfoLine -Label "本機模型" -Value $(if ($active) { $active.Name } else { "（尚未啟用）" }) -Color $(if ($active) { "White" } else { "DarkGray" }) `
                -Note $(if ($active) { "檔位 $((Get-VramProfile -RootDir $RootDir -ProfileKey (Get-EffectiveProfileKey -RootDir $RootDir -Config $cfg)).Label)" } else { "" })
            Write-InfoLine -Label "Llama 位址" -Value $dash.AddressText -Color $dash.AddressColor
            Write-InfoLine -Label "協作 Skill" -Value $(if ($skillOk) { "local-coder 已安裝" } else { "尚未安裝（啟動 Claude Code 時自動安裝）" }) -Color $(if ($skillOk) { "Green" } else { "DarkGray" })
            Write-Host (Get-LineDivider) -ForegroundColor DarkCyan
        }
}

function global:Invoke-ClaudeAutostartToggle {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    Show-Screen -Subtitle "開機自動啟動" -RootDir $RootDir
    $on = Test-ClaudeAutostart -RootDir $RootDir
    if ($on) {
        $path = Set-ClaudeAutostart -RootDir $RootDir -Enabled $false
        Write-Status -Level "OK" -Message "已關閉開機自動啟動（已移除 $path）"
    } else {
        Write-Status -Level "WARN" -Message "這會在主機的「啟動」資料夾建立一個捷徑（PortableDEV 本身不會寫入其他主機位置）。"
        Write-Host "  隨身碟未插入或磁碟代號改變時，開機時會出現找不到檔案的提示；可隨時回此選單關閉。" -ForegroundColor Gray
        if (-not (Confirm-CursorYesNo -Prompt "確定要開啟開機自動啟動 Remote Control？" -DefaultYes $true)) { return }
        try {
            $path = Set-ClaudeAutostart -RootDir $RootDir -Enabled $true
            Write-Status -Level "OK" -Message "已建立：$path"
        } catch {
            Write-Status -Level "ERR" -Message "建立捷徑失敗：$($_.Exception.Message)"
        }
    }
    Wait-UserPause
}

function global:Invoke-ClaudeShortcutCreate {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    Show-Screen -Subtitle "建立獨立啟動捷徑" -RootDir $RootDir
    $specs = @(Get-ClaudeShortcutSpecs -RootDir $RootDir)
    try {
        foreach ($s in @($specs | Where-Object { $_.Kind -eq "Root" })) {
            New-PortableShortcut -Path $s.Path -Arguments $s.Args -Description $s.Desc -WindowStyle $s.Style -RootDir $RootDir
            Write-Status -Level "OK" -Message "已建立：$($s.Path)"
        }
        if (Confirm-CursorYesNo -Prompt "是否也在主機桌面建立相同的兩個捷徑？" -DefaultYes $false) {
            foreach ($s in @($specs | Where-Object { $_.Kind -eq "Desktop" })) {
                New-PortableShortcut -Path $s.Path -Arguments $s.Args -Description $s.Desc -WindowStyle $s.Style -RootDir $RootDir
                Write-Status -Level "OK" -Message "已建立：$($s.Path)"
            }
        }
        Write-Host ""
        Write-Host "  升級 PortableDEV 後，啟動新版一次即會自動把這些捷徑改指向新版。" -ForegroundColor Gray
    } catch {
        Write-Status -Level "ERR" -Message "建立捷徑失敗：$($_.Exception.Message)"
    }
    Wait-UserPause
}

function global:Invoke-LocalCoderReinstall {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    Show-Screen -Subtitle "本機協作 Skill" -RootDir $RootDir
    if (-not (Confirm-CursorYesNo -Prompt "將覆寫 local-coder 的 SKILL.md 與 delegate.ps1（自行修改的內容會遺失），確定？" -DefaultYes $false)) { return }
    try {
        $r = Install-LocalCoderSkill -RootDir $RootDir -Force
        Write-Status -Level "OK" -Message "已寫入：$($r.Written -join '、')"
    } catch {
        Write-Status -Level "ERR" -Message $_.Exception.Message
    }
    Wait-UserPause
}
