# ==============================================================================
# ui_launcher.ps1 - 可攜式開發環境啟動器主程式與環境掛載進入點
# ==============================================================================

$ErrorActionPreference = "Stop"
$RootDir = if ($env:PORTABLE_DEV_ROOT) { $env:PORTABLE_DEV_ROOT } else { Split-Path -Parent $PSScriptRoot }
$env:PORTABLE_DEV_ROOT = $RootDir

try {
    # <DEV_ONLY_START>
    if (-not (Get-Module -Name "sys_core"))   { Import-Module (Join-Path $PSScriptRoot "sys_core.psm1") -Global }
    if (-not (Get-Module -Name "ui_toolkit")) { Import-Module (Join-Path $PSScriptRoot "ui_toolkit.psm1") -Global }
    . (Join-Path $PSScriptRoot "sys_updater.ps1")
    . (Join-Path $PSScriptRoot "svc_ai_runtime.ps1")
    # <DEV_ONLY_END>

    Initialize-PortableDirs -RootDir $RootDir
    Invoke-SelfUpdateCheck -RootDir $RootDir -SilentIfLatest

    function Get-EnvironmentSummary {
        param([string]$RootDir)
        $toolsCfg    = Get-ToolsConfig -RootDir $RootDir
        $stateCache  = Get-ToolState -RootDir $RootDir
        $orderedKeys = @($toolsCfg.Keys | Sort-Object { if ($toolsCfg[$_].Order) { $toolsCfg[$_].Order } else { 999 } })

        $enabledAgents = @()

        foreach ($k in $orderedKeys) {
            if (Test-ToolEnabled -RootDir $RootDir -ToolKey $k -StateCache $stateCache) {
                $meta = $toolsCfg[$k]
                if ($meta.Category -eq "Agent") {
                    $enabledAgents += $meta.Name
                }
            }
        }

        $llama = Get-LlamaDashboardInfo -RootDir $RootDir

        return @{
            AgentsText   = if ($enabledAgents.Count -gt 0) { $enabledAgents -join "、" } else { "無（可至管理中心安裝或啟用）" }
            LlamaText    = $llama.AddressText
            LlamaColor   = $llama.AddressColor
            ModelText    = $llama.ModelText
            ModelColor   = $llama.ModelColor
        }
    }

    function Start-EnvironmentProfile {
        param([string]$Choice)

        $profileMap = @{
            "1" = @{
                Title    = "Portable VS Code"
                Tools    = @("git", "jdk25", "uv", "nodejs", "agy", "codex", "claude", "opencode", "vscode")
                Required = @("vscode")
            }
            "2" = @{
                Title    = "Portable Dev CMD"
                Tools    = @("git", "jdk25", "uv", "nodejs", "agy", "codex", "claude", "opencode")
                Required = @()
            }
            "3" = @{
                Title    = "Portable Dev PS"
                Tools    = @("git", "jdk25", "uv", "nodejs", "agy", "codex", "claude", "opencode")
                Required = @()
            }
            "4" = @{
                Title    = "Portable Android Debug [JDK 17]"
                Tools    = @("git", "jdk17", "uv", "nodejs", "android")
                Required = @("android", "jdk17")
            }
        }

        if (-not $profileMap.ContainsKey($Choice)) { return }

        $selected = $profileMap[$Choice]
        Clear-Host
        Show-Header -Subtitle $selected.Title -RootDir $RootDir
        Write-Host ""
        Write-Status -Level "INFO" -Message "正在掛載 $($selected.Title)..."

        try {
            $mountedTools = @(Mount-PortableProfile -RootDir $RootDir -ToolKeys $selected.Tools -RequiredTools $selected.Required)
            $envReport    = Get-EnvironmentCheckReport -RootDir $RootDir -MountedToolKeys $mountedTools
            Show-EnvironmentReport -Report $envReport

            $toolsCfg      = Get-ToolsConfig -RootDir $RootDir
            $mountedAgents = @($mountedTools | Where-Object { $toolsCfg[$_].Category -eq "Agent" } | ForEach-Object { $toolsCfg[$_].Name })
            if ($mountedAgents.Count -gt 0) {
                Write-Status -Level "INFO" -Message "已掛載 AI Agent：$($mountedAgents -join '、')"
            }

            $wsDir = Join-Path $RootDir "workspace"
            Set-Location $wsDir

            switch ($Choice) {
                "1" {
                    if (Get-Command "Invoke-SvcRuntime" -ErrorAction SilentlyContinue) {
                        Invoke-SvcRuntime -RootDir $RootDir -Target "vscode" -Action "launch" -WorkspaceDir $wsDir
                    } else {
                        & (Join-Path $PSScriptRoot "svc_runtime.ps1") -RootDir $RootDir -Target "vscode" -Action "launch" -WorkspaceDir $wsDir
                    }

                    # 主視窗一律留守：作為 llama-server 唯一的生命週期守護者，並可隨時回主選單啟停服務或切換模型
                    Write-Host ""
                    $llamaInfo = Get-LlamaRuntimeInfo -RootDir $RootDir -NoCache
                    if ($null -ne $llamaInfo) {
                        Write-Status -Level "OK" -Message "Llama 服務運行中：$($llamaInfo.Url)/v1（PID $($llamaInfo.Pid)）"
                        Write-Host "  請保持此視窗開啟；關閉此視窗將自動停止服務並釋放 VRAM 與隨身碟檔案鎖定。" -ForegroundColor Yellow
                    } else {
                        Write-Status -Level "INFO" -Message "Llama 服務尚未啟動；如需讓 OpenCode 使用本地端模型，請回主選單按 [L] 啟動。"
                    }
                    Wait-UserPause -Message "<< 按任意鍵返回主選單（[L] 啟動/停止 Llama、[M] 切換模型） >>"
                    return
                }
                "2" {
                    Write-Status -Level "INFO" -Message "已進入 CMD 控制台（輸入 exit 可返回主選單）`n"
                    Start-Process -FilePath "cmd.exe" -ArgumentList "/k `"title $($selected.Title)`"" -WorkingDirectory $wsDir -NoNewWindow -Wait
                }
                { $_ -in "3", "4" } {
                    if ($Choice -eq "4") {
                        if (Get-Command "Invoke-SvcRuntime" -ErrorAction SilentlyContinue) {
                            Invoke-SvcRuntime -RootDir $RootDir -Target "android" -Action "sync"
                        } else {
                            & (Join-Path $PSScriptRoot "svc_runtime.ps1") -RootDir $RootDir -Target "android" -Action "sync"
                        }
                    }
                    Write-Status -Level "OK" -Message "已進入 PowerShell 環境（輸入 exit 可返回主選單）`n"
                    Start-Process -FilePath "powershell.exe" -ArgumentList "-NoLogo -NoProfile -NoExit -Command `"`$Host.UI.RawUI.WindowTitle = '$($selected.Title)'`"" -WorkingDirectory $wsDir -NoNewWindow -Wait
                }
            }
        } catch {
            Write-Host ""
            Write-Status -Level "WARN" -Message $_.Exception.Message
            Wait-UserPause -Message "<< 按任意鍵返回主選單 >>"
        }
    }

    $appCfg = Get-AppConfig -RootDir $RootDir
    $appVer = Get-AppVersion -RootDir $RootDir
    $Host.UI.RawUI.WindowTitle = "$($appCfg.AppName) v$appVer (Portable Dev)"

    $mainMenuItems = @(
        @{
            Key     = "1"
            Label   = "VS Code"
            Desc    = "啟動可攜版 VS Code"
            Action  = { Start-EnvironmentProfile -Choice "1" }
            NoPause = $true
        }
        @{
            Key     = "2"
            Label   = "CMD 控制台"
            Desc    = "開啟可攜式 CMD 終端機"
            Action  = { Start-EnvironmentProfile -Choice "2" }
            NoPause = $true
        }
        @{
            Key     = "3"
            Label   = "PowerShell"
            Desc    = "開啟可攜式 PowerShell 終端機"
            Action  = { Start-EnvironmentProfile -Choice "3" }
            NoPause = $true
        }
        @{
            Key     = "4"
            Label   = "Android 除錯"
            Desc    = "強制掛載 OpenJDK 17 與 Android CLI"
            Action  = { Start-EnvironmentProfile -Choice "4" }
            NoPause = $true
        }
        @{ Separator = $true }
        @{
            Key     = "L"
            Label   = "啟動/停止 Llama"
            Desc    = "一鍵切換本地端 llama-server 背景推論服務（隨時載入或釋放 VRAM）"
            Action  = { Invoke-LlamaServiceToggle -RootDir $RootDir }
            NoPause = $true
        }
        @{
            Key     = "M"
            Label   = "本地端 AI 管理"
            Desc    = "管理 GGUF 模型下載、單選啟用、編輯資訊與四檔 VRAM 參數"
            Action  = { & (Join-Path $PSScriptRoot "ui_ai_manager.ps1") }
            NoPause = $true
        }
        @{
            Key     = "U"
            Label   = "工具管理中心"
            Desc    = "進行工具的安裝、更新、移除與啟用/停用"
            Action  = { & (Join-Path $PSScriptRoot "ui_updater.ps1") }
            NoPause = $true
        }
    )

    $mainFooterItems = @(
        @{ Key = "0"; Label = "離開系統"; Desc = "關閉可攜式開發環境啟動器"; Action = { return "EXIT" }; NoPause = $true }
    )

    $renderMainDashboard = {
        $summary = Get-EnvironmentSummary -RootDir $RootDir
        $div     = Get-LineDivider
        Write-Host "  Llama 位址  ：" -NoNewline -ForegroundColor DarkCyan
        Write-Host $summary.LlamaText -ForegroundColor $summary.LlamaColor
        Write-Host "  啟用模型    ：" -NoNewline -ForegroundColor DarkCyan
        Write-Host $summary.ModelText -ForegroundColor $summary.ModelColor
        Write-Host "  已啟用代理  ：$($summary.AgentsText)" -ForegroundColor DarkCyan
        Write-Host $div -ForegroundColor DarkCyan
    }

    # 啟動時若上次異常中斷遺留孤兒 llama-server，先行偵測並掛上回收機制
    if (Test-LlamaServerRunning -RootDir $RootDir) {
        Register-LlamaCleanupHooks -RootDir $RootDir
    }

    try {
        Invoke-CursorMenu `
            -Subtitle "主選單" `
            -MenuItems $mainMenuItems `
            -FooterItems $mainFooterItems `
            -RenderHeaderExtra $renderMainDashboard `
            -RootDir $RootDir
    } finally {
        # [0] 離開系統 / 執行期例外：保證回收推論程序，解除 .gguf 與 CUDA DLL 檔案鎖定
        [void](Stop-LlamaServerBackground -RootDir $RootDir -Quiet)
    }
}
catch {
    try { [Console]::CursorVisible = $true } catch {}
    $errReport = @"

==================== [FATAL ERROR] ====================
錯誤訊息: $($_.Exception.Message)
發生位置: $($_.InvocationInfo.ScriptName) 第 $($_.InvocationInfo.ScriptLineNumber) 行
錯誤程式碼: $($_.InvocationInfo.Line.Trim())
堆疊追蹤:
$($_.ScriptStackTrace)
=======================================================
"@
    Write-Host $errReport -ForegroundColor Red
    if ($RootDir) {
        $errReport | Out-File -FilePath (Join-Path $RootDir "error_debug.log") -Encoding UTF8
    }
    Write-Host "詳細錯誤已寫入 error_debug.log，按任意鍵結束..." -ForegroundColor Yellow
    [void][Console]::ReadKey($true)
    exit 1
}

