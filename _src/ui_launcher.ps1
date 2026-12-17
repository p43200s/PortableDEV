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
    . (Join-Path $PSScriptRoot "svc_claude.ps1")
    . (Join-Path $PSScriptRoot "svc_git.ps1")
    # <DEV_ONLY_END>

    # 命令列參數（捷徑 / 開機自動啟動使用）：--claude 直接啟動 Claude Code、--claude-rc 直接啟動 Remote Control
    # 讀取後立即清除，避免傳給之後啟動的子程序
    $launchArgs = @(([string]$env:PORTABLE_DEV_ARGS) -split '\s+' | Where-Object { $_ })
    $env:PORTABLE_DEV_ARGS = $null
    $directMode = if ($launchArgs -contains "--claude-rc") { "rc" } elseif ($launchArgs -contains "--claude") { "code" } else { $null }

    Initialize-PortableDirs -RootDir $RootDir
    # 主程式本身也進入沙盒：Add-Type 編譯暫存、llama-server（CUDA 快取）等子程序皆不寫入主機
    Set-SandboxEnvironment -RootDir $RootDir
    try { Repair-ClaudeShortcuts -RootDir $RootDir } catch {}
    # 沙盒 data\.gitconfig 固定 credential.helper = manager（覆蓋 Portable Git 系統層的 helper-selector，避免 token 寫入主機）
    try { [void](Initialize-GitCredentialConfig -RootDir $RootDir) } catch {}
    try { Set-MenuMouseEnabled (Get-LauncherSettings -RootDir $RootDir).MouseEnabled } catch {}

    if ($directMode) {
        # 直接模式：略過更新檢查與主選單，Claude 結束後回收 llama-server 並關閉
        try { Start-ClaudeSession -RootDir $RootDir -Mode $directMode -Direct }
        finally { [void](Stop-LlamaServerBackground -RootDir $RootDir -Quiet) }
        return
    }

    Invoke-SelfUpdateCheck -RootDir $RootDir -SilentIfLatest

    # 呼叫統一執行期服務（單檔模式為記憶體函式，開發模式為外部腳本）
    function Invoke-Runtime {
        param([hashtable]$Params)
        if (Get-Command "Invoke-SvcRuntime" -ErrorAction SilentlyContinue) { Invoke-SvcRuntime @Params }
        else { & (Join-Path $PSScriptRoot "svc_runtime.ps1") @Params }
    }

    function Start-EnvironmentProfile {
        param([string]$Choice)

        $devTools   = @("git", "jdk25", "uv", "rust", "nodejs", "llamacpp", "agy", "codex", "claude", "opencode")
        $profileMap = @{
            "1" = @{ Title = "Portable VS Code";                Tools = $devTools + "vscode";                         Required = @("vscode") }
            "2" = @{ Title = "Portable Dev CMD";                Tools = $devTools;                                    Required = @() }
            "3" = @{ Title = "Portable Dev PS";                 Tools = $devTools;                                    Required = @() }
            "4" = @{ Title = "Portable Android Debug [JDK 17]"; Tools = @("git", "jdk17", "uv", "nodejs", "android"); Required = @("android", "jdk17") }
        }
        if (-not $profileMap.ContainsKey($Choice)) { return }

        $selected = $profileMap[$Choice]
        Show-Screen -Subtitle $selected.Title -RootDir $RootDir
        Write-Status -Level "INFO" -Message "正在掛載 $($selected.Title)..."

        try {
            $mountedTools = @(Mount-PortableProfile -RootDir $RootDir -ToolKeys $selected.Tools -RequiredTools $selected.Required)
            $envReport    = Get-EnvironmentCheckReport -RootDir $RootDir -MountedToolKeys $mountedTools
            $gitCred      = $null
            if ($mountedTools -contains "git") {
                try {
                    [void](Initialize-GitCredentialConfig -RootDir $RootDir)
                    $gitCred = Get-GitCredentialStatus -RootDir $RootDir
                    $envReport.EnvSummary += @{ Label = "Git 認證"; Value = "$($gitCred.Text)" }
                } catch {}
            }
            Show-EnvironmentReport -Report $envReport
            if ($gitCred -and -not $gitCred.Ok) {
                Write-Status -Level "WARN" -Message "Git 認證設定可能讓 token 寫入主機，請至主選單 [G] Git / GitHub 帳號 >「修復認證設定」。"
            }

            $toolsCfg      = Get-ToolsConfig -RootDir $RootDir
            $mountedAgents = @($mountedTools | Where-Object { $toolsCfg[$_].Category -eq "Agent" } | ForEach-Object { $toolsCfg[$_].Name })
            if ($mountedAgents.Count -gt 0) {
                Write-Status -Level "INFO" -Message "已掛載 AI Agent：$($mountedAgents -join '、')"
            }

            $wsDir = Join-Path $RootDir "workspace"
            Set-Location $wsDir

            switch ($Choice) {
                "1" {
                    Invoke-Runtime @{ RootDir = $RootDir; Target = "vscode"; Action = "launch"; WorkspaceDir = $wsDir }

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
                    if ($Choice -eq "4") { Invoke-Runtime @{ RootDir = $RootDir; Target = "android"; Action = "sync" } }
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
        @{ Key = "1"; Label = "VS Code";      Desc = "啟動可攜版 VS Code";                 Action = { Start-EnvironmentProfile -Choice "1" } }
        @{ Key = "2"; Label = "CMD 控制台";   Desc = "開啟可攜式 CMD 終端機";              Action = { Start-EnvironmentProfile -Choice "2" } }
        @{ Key = "3"; Label = "PowerShell";   Desc = "開啟可攜式 PowerShell 終端機";       Action = { Start-EnvironmentProfile -Choice "3" } }
        @{ Key = "4"; Label = "Android 除錯"; Desc = "強制掛載 OpenJDK 17 與 Android CLI"; Action = { Start-EnvironmentProfile -Choice "4" } }
        @{ Key = "5"; Label = "Claude Code";  Desc = "在 workspace 啟動 Claude Code / Remote Control、開機自動啟動、獨立捷徑與本機模型協作"; Action = { Show-ClaudeMenu -RootDir $RootDir } }
        @{ Key = "G"; Label = "Git / GitHub 帳號"; Desc = "登入或登出多個 GitHub 帳號、為各 repo 綁定帳號與提交者身分、檢查 token 是否只存在 data"; Action = { Show-GitAccountMenu -RootDir $RootDir } }
        @{ Separator = $true }
        @{
            Key = "L"; Label = "啟動/停止 Llama"
            Desc = "一鍵切換本地端 llama-server 背景推論服務（隨時載入或釋放 VRAM）"
            Action = { Invoke-LlamaServiceToggle -RootDir $RootDir }
        }
        @{
            Key = "M"; Label = "本地端 AI 管理"
            Desc = "管理 GGUF 模型下載、單選啟用、編輯資訊與硬體參數檔位（可綁定給各模型）"
            Action = { & (Join-Path $PSScriptRoot "ui_ai_manager.ps1") }
        }
        @{
            Key = "U"; Label = "工具管理中心"
            Desc = "進行工具的安裝、更新、移除與啟用/停用"
            Action = { & (Join-Path $PSScriptRoot "ui_tool_manager.ps1") }
        }
    )

    $renderMainDashboard = {
        $toolsCfg   = Get-ToolsConfig -RootDir $RootDir
        $stateCache = Get-ToolState -RootDir $RootDir
        $agents     = @($toolsCfg.Keys | Sort-Object { $toolsCfg[$_].Order } |
                        Where-Object { $toolsCfg[$_].Category -eq "Agent" -and (Test-ToolEnabled -RootDir $RootDir -ToolKey $_ -StateCache $stateCache) } |
                        ForEach-Object { $toolsCfg[$_].Name })
        $llama      = Get-LlamaDashboardInfo -RootDir $RootDir

        Write-InfoLine -Label "Llama 位址" -Value $llama.AddressText -Color $llama.AddressColor
        Write-InfoLine -Label "啟用模型" -Value $llama.ModelText -Color $llama.ModelColor
        Write-InfoLine -Label "已啟用代理" -Value $(if ($agents.Count -gt 0) { $agents -join "、" } else { "無（可至管理中心安裝或啟用）" }) -Color "DarkCyan"
        Write-Host (Get-LineDivider) -ForegroundColor DarkCyan
    }

    # 啟動時若上次異常中斷遺留孤兒 llama-server，先行偵測並掛上回收機制
    if (Test-LlamaServerRunning -RootDir $RootDir) {
        Register-LlamaCleanupHooks -RootDir $RootDir
    }

    try {
        Invoke-InteractiveMenu -Subtitle "主選單" -Items $mainMenuItems -Header $renderMainDashboard -RootDir $RootDir -NoEscape `
            -Buttons @(New-ExitButton -Label "離開系統" -Desc "關閉可攜式開發環境啟動器")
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

