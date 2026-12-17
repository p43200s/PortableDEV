# ==============================================================================
# svc_ai_runtime.ps1 - 本地端 llama-server 背景服務生命週期管理
# （Port 自動避讓、執行期狀態追蹤、OpenCode 設定同步、智慧留守與全場景資源釋放）
# 本檔以函式庫形式載入（dot-source），所有函式皆宣告於 global 範圍，
# 讓 sys_core 模組內執行的安裝器（例如 app_llamacpp.ps1）也能呼叫 Stop-LlamaServerBackground。
# ==============================================================================

# ==============================================================================
# 路徑、顯示名稱與健康檢查原語
# ==============================================================================

function global:Get-LlamaPaths {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $dir = [System.IO.Path]::GetFullPath((Join-Path $RootDir "apps\LlamaCpp"))
    return @{
        Dir         = $dir
        Exe         = Join-Path $dir "llama-server.exe"
        RuntimeFile = Join-Path $RootDir "data\llama_runtime.json"
        OutLog      = Join-Path $RootDir "data\logs\llama-server.out.log"
        ErrLog      = Join-Path $RootDir "data\logs\llama-server.err.log"
    }
}

function global:Get-LlamaVariantLabel {
    param([string]$Variant)
    switch ($Variant) {
        "cuda12" { return "CUDA 12" }
        "cuda13" { return "CUDA 13" }
        "vulkan" { return "Vulkan" }
        default  { return $(if ([string]::IsNullOrWhiteSpace($Variant)) { "未知後端" } else { $Variant }) }
    }
}

function global:Get-LlamaConnectHost {
    # 監聽位址為 0.0.0.0 / :: 時，本機連線一律走 127.0.0.1
    param([string]$BindHost)
    if ([string]::IsNullOrWhiteSpace($BindHost) -or $BindHost -in @("0.0.0.0", "::", "[::]")) { return "127.0.0.1" }
    return $BindHost
}

function global:Test-LlamaHealth {
    param(
        [string]$BindHost = "127.0.0.1",
        [int]$Port,
        [int]$TimeoutSec = 2
    )
    $target = Get-LlamaConnectHost -BindHost $BindHost
    try {
        $resp = Invoke-WebRequest -Uri "http://${target}:$Port/health" -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction Stop
        return ($resp.StatusCode -eq 200)
    } catch {
        return $false
    }
}

# ==============================================================================
# Port 占用偵測與自動遞增避讓
# ==============================================================================

function global:Get-LlamaListeningPorts {
    $set = New-Object 'System.Collections.Generic.HashSet[int]'
    try {
        $listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
        foreach ($ep in $listeners) { [void]$set.Add([int]$ep.Port) }
    } catch {}
    return ,$set
}

function global:Test-TcpPortBindable {
    # 實際嘗試綁定，以涵蓋 Hyper-V / WinNAT 保留埠段等「未顯示於 LISTEN 清單卻無法使用」的情況
    param(
        [string]$BindHost = "127.0.0.1",
        [int]$Port
    )
    $listener = $null
    try {
        $ip = $null
        if (-not [System.Net.IPAddress]::TryParse((Get-LlamaConnectHost -BindHost $BindHost), [ref]$ip)) {
            $ip = [System.Net.IPAddress]::Loopback
        }
        $listener = New-Object System.Net.Sockets.TcpListener($ip, $Port)
        $listener.Server.ExclusiveAddressUse = $true
        $listener.Start()
        return $true
    } catch {
        return $false
    } finally {
        if ($null -ne $listener) { try { $listener.Stop() } catch {} }
    }
}

function global:Find-AvailableLlamaPort {
    # 自 StartPort 起依序測試，最多向後掃描 MaxScan 個埠號，回傳第一個完全空閒者（找不到回傳 $null）
    param(
        [string]$BindHost = "127.0.0.1",
        [int]$StartPort = 8080,
        [int]$MaxScan = 50
    )
    $used = Get-LlamaListeningPorts
    for ($p = $StartPort; $p -lt ($StartPort + $MaxScan) -and $p -le 65535; $p++) {
        if ($used.Contains($p)) { continue }
        if (Test-TcpPortBindable -BindHost $BindHost -Port $p) { return $p }
    }
    return $null
}

# ==============================================================================
# 執行期狀態追蹤 (data\llama_runtime.json)
# ==============================================================================

function global:Clear-LlamaInfoCache {
    $global:PortableLlamaInfoCache = $null
    $global:PortableLlamaDashCache = $null
}

function global:Get-LlamaRuntimeInfo {
    # 驗證記錄中的 Pid 仍是 $RootDir\apps\LlamaCpp\llama-server.exe，並以 /health 判定是否可服務；程序不存在回傳 $null
    param(
        [string]$RootDir = $env:PORTABLE_DEV_ROOT,
        [switch]$NoCache,
        [int]$HealthTimeoutSec = 1
    )

    if (-not $NoCache -and $global:PortableLlamaInfoCache) {
        if (((Get-Date) - $global:PortableLlamaInfoCache.At).TotalSeconds -lt 2) {
            return $global:PortableLlamaInfoCache.Info
        }
    }

    $info  = $null
    $paths = Get-LlamaPaths -RootDir $RootDir

    if (Test-Path -LiteralPath $paths.RuntimeFile) {
        $st     = Read-JsonData -Path $paths.RuntimeFile
        $procId = 0
        if ($st.ContainsKey("Pid")) { [void][int]::TryParse([string]$st["Pid"], [ref]$procId) }

        $isOurs = $false
        if ($procId -gt 0) {
            $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
            if ($proc) {
                try {
                    $procPath = [string]$proc.Path
                    $isOurs   = (-not [string]::IsNullOrWhiteSpace($procPath)) -and [string]::Equals([System.IO.Path]::GetFullPath($procPath), $paths.Exe, [System.StringComparison]::OrdinalIgnoreCase)
                } catch {}
            }
        }

        if ($isOurs) {
            $bindHost = if ($st.ContainsKey("Host") -and -not [string]::IsNullOrWhiteSpace([string]$st["Host"])) { [string]$st["Host"] } else { "127.0.0.1" }
            $port     = 0
            [void][int]::TryParse([string]$st["ActualPort"], [ref]$port)
            $info = [PSCustomObject]@{
                Pid        = $procId
                Host       = $bindHost
                ActualPort = $port
                ModelId    = [string]$st["ModelId"]
                Variant    = [string]$st["Variant"]
                StartedAt  = [string]$st["StartedAt"]
                Healthy    = (Test-LlamaHealth -BindHost $bindHost -Port $port -TimeoutSec $HealthTimeoutSec)
                Url        = "http://$(Get-LlamaConnectHost -BindHost $bindHost):$port"
            }
        } else {
            # 記錄已過期（程序不存在或已被其他程式取代 Pid）：清除殘留狀態檔
            Remove-Item -LiteralPath $paths.RuntimeFile -Force -ErrorAction SilentlyContinue
        }
    }

    $global:PortableLlamaInfoCache = @{ At = (Get-Date); Info = $info }
    return $info
}

function global:Test-LlamaServerRunning {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    return ($null -ne (Get-LlamaRuntimeInfo -RootDir $RootDir -NoCache))
}

function global:Get-LlamaDashboardInfo {
    # 主選單儀表板用（含 1.5 秒快取，避免每次按鍵重繪都讀檔與連線）
    param(
        [string]$RootDir = $env:PORTABLE_DEV_ROOT,
        [switch]$NoCache
    )
    if (-not $NoCache -and $global:PortableLlamaDashCache) {
        if (((Get-Date) - $global:PortableLlamaDashCache.At).TotalSeconds -lt 1.5) {
            return $global:PortableLlamaDashCache.Data
        }
    }

    $result = @{
        AddressText  = "未安裝（可至 [U] 工具管理中心 安裝）"
        AddressColor = "DarkGray"
        ModelText    = "-"
        ModelColor   = "DarkGray"
    }

    try {
        $manifest = Get-InstalledManifest -RootDir $RootDir
        $stateMap = Get-ToolState -RootDir $RootDir
        if (Test-ToolInstalled -RootDir $RootDir -ToolKey "llamacpp" -ManifestCache $manifest) {
            $variantText = Get-LlamaVariantLabel -Variant (Get-InstalledToolVariant -RootDir $RootDir -ToolKey "llamacpp" -ManifestCache $manifest)
            $enabled     = Test-ToolEnabled -RootDir $RootDir -ToolKey "llamacpp" -StateCache $stateMap -ManifestCache $manifest

            if (-not $enabled) {
                $result.AddressText  = "已停用"
                $result.AddressColor = "DarkGray"
            } else {
                $info = Get-LlamaRuntimeInfo -RootDir $RootDir
                if ($null -ne $info -and $info.Healthy) {
                    $result.AddressText  = "$($info.Url) ($variantText)"
                    $result.AddressColor = "Green"
                } elseif ($null -ne $info) {
                    $result.AddressText  = "啟動中或無回應 (Port $($info.ActualPort) - $variantText)"
                    $result.AddressColor = "Yellow"
                } else {
                    $result.AddressText  = "未啟動 (待命 - $variantText)"
                    $result.AddressColor = "Cyan"
                }
            }

            $cfg    = Get-ModelsConfig -RootDir $RootDir
            $active = @($cfg.Models | Where-Object { $_.Id -eq $cfg.ActiveModelId }) | Select-Object -First 1
            if ($active) {
                $result.ModelText  = [string]$active.Name
                $result.ModelColor = "White"
            } else {
                $result.ModelText  = "尚未啟用（請至 [M] 本地端 AI 管理 下載並啟用模型）"
                $result.ModelColor = "Yellow"
            }
        }
    } catch {
        $result.AddressText  = "狀態讀取失敗：$($_.Exception.Message)"
        $result.AddressColor = "Red"
    }

    $global:PortableLlamaDashCache = @{ At = (Get-Date); Data = $result }
    return $result
}

# ==============================================================================
# OpenCode 自動化設定同步 (data\.config\opencode\opencode.json，Read-Modify-Write)
# ==============================================================================

function global:Sync-OpenCodeConfig {
    param(
        [string]$RootDir = $env:PORTABLE_DEV_ROOT,
        [int]$ActualPort = 0
    )

    $cfg    = Get-ModelsConfig -RootDir $RootDir
    $rt     = (Get-AppConfig -RootDir $RootDir).AiRuntime
    $srvCfg = $cfg.ServerConfig

    if ($ActualPort -le 0) {
        $info       = Get-LlamaRuntimeInfo -RootDir $RootDir -NoCache
        $ActualPort = if ($null -ne $info -and $info.ActualPort -gt 0) { [int]$info.ActualPort } else { [int]$srvCfg.PreferredPort }
    }

    $ocPath = Join-Path $RootDir "data\.config\opencode\opencode.json"
    $oc     = ConvertTo-PlainData (Read-JsonData -Path $ocPath)
    if ($null -eq $oc) { $oc = @{} }

    if (-not $oc.ContainsKey('$schema')) { $oc['$schema'] = "https://opencode.ai/config.json" }

    # 僅同步 Models\ 內「已下載」的模型，並明確宣告 context 與 output 上限避免 OpenCode 誤判截斷
    $modelsDir = Get-ModelsDir -RootDir $RootDir
    $ctxLimit  = [int]$srvCfg.CtxSize
    $outLimit  = if ($srvCfg.ContainsKey("OutputLimit") -and [int]$srvCfg.OutputLimit -gt 0) {
        [int]$srvCfg.OutputLimit
    } else {
        [Math]::Min(16384, [Math]::Floor($ctxLimit / 4))
    }

    $modelMap  = @{}
    foreach ($m in $cfg.Models) {
        if (Test-Path -LiteralPath (Join-Path $modelsDir $m.FileName)) {
            # 啟用中模型採用實際 ServerConfig；其他模型依各自綁定（或全域）檔位宣告上限
            $mCtx, $mOut = $ctxLimit, $outLimit
            if ($m.Id -ne $cfg.ActiveModelId) {
                $p = Get-VramProfile -RootDir $RootDir -ProfileKey (Get-EffectiveProfileKey -RootDir $RootDir -Config $cfg -ModelId $m.Id)
                $mCtx, $mOut = [int]$p.CtxSize, [int]$p.OutputLimit
            }
            $modelMap[$m.Id] = @{
                name  = [string]$m.Name
                limit = @{
                    context = $mCtx
                    output  = $mOut
                }
            }
        }
    }

    $providers = if ($oc["provider"] -is [hashtable]) { $oc["provider"] } else { @{} }
    $providers["llamacpp"] = @{
        npm     = "@ai-sdk/openai-compatible"
        name    = "llama.cpp (本地端)"
        options = @{
            baseURL = "http://$(Get-LlamaConnectHost -BindHost $srvCfg.Host):$ActualPort/v1"
            apiKey  = [string]$rt.ApiKey
        }
        models  = $modelMap
    }
    $oc["provider"] = $providers

    # 綁定預設模型；若啟用中模型不存在，僅移除原本指向 llamacpp 的綁定，不動使用者指向其他供應商的設定
    if (-not [string]::IsNullOrWhiteSpace($cfg.ActiveModelId) -and $modelMap.ContainsKey($cfg.ActiveModelId)) {
        $oc["model"] = "llamacpp/$($cfg.ActiveModelId)"
    } elseif ($oc.ContainsKey("model") -and ([string]$oc["model"]).StartsWith("llamacpp/")) {
        $oc.Remove("model")
    }

    Write-JsonData -Path $ocPath -Data $oc -Depth 8
}

# ==============================================================================
# 全場景資源回收掛鉤（Win32 Console 關閉攔截 + PowerShell.Exiting）
# ==============================================================================

function global:Register-LlamaCleanupHooks {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)

    $paths = Get-LlamaPaths -RootDir $RootDir

    if (-not ('PortableDevConsoleGuard' -as [type])) {
        $src = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;

public static class PortableDevConsoleGuard
{
    private delegate bool HandlerRoutine(int ctrlType);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetConsoleCtrlHandler(HandlerRoutine handler, bool add);

    private static HandlerRoutine _handler;
    private static string _llamaDir = "";
    private static string _runtimeFile = "";
    private static bool _registered = false;

    public static bool Register(string llamaDir, string runtimeFile)
    {
        _llamaDir = llamaDir;
        _runtimeFile = runtimeFile;
        if (_registered) { return true; }
        _handler = new HandlerRoutine(OnCtrl);
        _registered = SetConsoleCtrlHandler(_handler, true);
        return _registered;
    }

    public static void Cleanup()
    {
        try
        {
            string prefix = _llamaDir.TrimEnd('\\') + "\\";
            foreach (Process p in Process.GetProcessesByName("llama-server"))
            {
                try
                {
                    string path = p.MainModule.FileName;
                    if (path != null && path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
                    {
                        p.Kill();
                        p.WaitForExit(3000);
                    }
                }
                catch { }
            }
        }
        catch { }
        try { if (_runtimeFile.Length > 0 && File.Exists(_runtimeFile)) { File.Delete(_runtimeFile); } } catch { }
    }

    // 2 = CTRL_CLOSE_EVENT（點擊視窗右上角 X）、5 = CTRL_LOGOFF_EVENT、6 = CTRL_SHUTDOWN_EVENT
    private static bool OnCtrl(int ctrlType)
    {
        if (ctrlType == 2 || ctrlType == 5 || ctrlType == 6) { Cleanup(); }
        return false;
    }
}
'@
        Add-Type -TypeDefinition $src -Language CSharp -ErrorAction Stop
    }

    [void][PortableDevConsoleGuard]::Register($paths.Dir, $paths.RuntimeFile)

    if (-not $global:PortableLlamaExitHookRegistered) {
        $null = Register-EngineEvent -SourceIdentifier PowerShell.Exiting -SupportEvent `
            -MessageData @{ Dir = $paths.Dir; File = $paths.RuntimeFile } `
            -Action {
                $d      = $Event.MessageData
                $prefix = ([string]$d.Dir).TrimEnd('\') + '\'
                foreach ($p in @(Get-Process -Name "llama-server" -ErrorAction SilentlyContinue)) {
                    try {
                        if ($p.Path -and $p.Path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                            $p.Kill()
                            [void]$p.WaitForExit(3000)
                        }
                    } catch {}
                }
                Remove-Item -LiteralPath $d.File -Force -ErrorAction SilentlyContinue
            }
        $global:PortableLlamaExitHookRegistered = $true
    }
}

# ==============================================================================
# 背景服務啟動 / 停止 / 重啟
# ==============================================================================

function global:Stop-LlamaServerBackground {
    # 精準終止隸屬於 $RootDir\apps\LlamaCpp\ 的 llama-server.exe（含孤兒程序）並清除狀態檔；回傳終止的程序數
    param(
        [string]$RootDir = $env:PORTABLE_DEV_ROOT,
        [switch]$Quiet
    )
    $paths  = Get-LlamaPaths -RootDir $RootDir
    $prefix = $paths.Dir.TrimEnd('\') + '\'
    $killed = 0

    foreach ($p in @(Get-Process -Name "llama-server" -ErrorAction SilentlyContinue)) {
        $isOurs = $false
        try { $isOurs = ($p.Path -and $p.Path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) } catch {}
        if (-not $isOurs) { continue }
        try { $p.Kill() } catch {}
        try { [void]$p.WaitForExit(8000) } catch {}
        $killed++
    }

    Remove-Item -LiteralPath $paths.RuntimeFile -Force -ErrorAction SilentlyContinue
    Clear-LlamaInfoCache

    if ($killed -gt 0 -and -not $Quiet) {
        Write-Status -Level "OK" -Message "已停止 llama-server 背景服務，VRAM 與模型檔案鎖定已釋放。"
    }
    return $killed
}

function global:Start-LlamaServerBackground {
    param(
        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )

    $paths = Get-LlamaPaths -RootDir $RootDir

    # 1. 前置檢查
    if (-not (Test-ToolInstalled -RootDir $RootDir -ToolKey "llamacpp") -or -not (Test-Path -LiteralPath $paths.Exe)) {
        throw "尚未安裝 llama.cpp 推論引擎！請先前往 [U] 工具管理中心 安裝（建議依顯卡選擇 CUDA 12 / 13 或 Vulkan 版本）。"
    }
    if (-not (Test-ToolEnabled -RootDir $RootDir -ToolKey "llamacpp")) {
        throw "llama.cpp 目前為停用狀態，請先至 [U] 工具管理中心 啟用。"
    }

    $cfg    = Get-ModelsConfig -RootDir $RootDir
    $active = @($cfg.Models | Where-Object { $_.Id -eq $cfg.ActiveModelId }) | Select-Object -First 1
    if (-not $active) {
        throw "尚未啟用任何模型，請先至 [M] 本地端 AI 管理中心 下載並啟用一個模型。"
    }
    $modelPath = Join-Path (Get-ModelsDir -RootDir $RootDir) $active.FileName
    if (-not (Test-Path -LiteralPath $modelPath)) {
        throw "啟用中的模型檔案不存在：$($active.FileName)。請至 [M] 本地端 AI 管理中心 重新下載。"
    }

    # 2. 已在運行則直接回傳現況；否則先清掉可能殘留的孤兒程序
    $running = Get-LlamaRuntimeInfo -RootDir $RootDir -NoCache
    if ($null -ne $running) { return $running }
    [void](Stop-LlamaServerBackground -RootDir $RootDir -Quiet)

    # 3. Port 占用偵測與自動遞增避讓
    $srv      = $cfg.ServerConfig
    $rtCfg    = (Get-AppConfig -RootDir $RootDir).AiRuntime
    $bindHost = [string]$srv.Host
    $prefPort = [int]$srv.PreferredPort
    $scanMax  = if ($rtCfg.PortScanRange) { [int]$rtCfg.PortScanRange } else { 50 }

    $port = Find-AvailableLlamaPort -BindHost $bindHost -StartPort $prefPort -MaxScan $scanMax
    if ($null -eq $port) {
        throw "自 Port $prefPort 起連續 $scanMax 個埠號皆被占用或無法綁定，無法啟動 llama-server。"
    }
    if ($port -ne $prefPort) {
        Write-Status -Level "WARN" -Message "Port $prefPort 已被占用，自動切換至 $port"
    }

    # 4. 組合 llama-server 參數
    $inv        = [System.Globalization.CultureInfo]::InvariantCulture
    $tempStr    = ([double]$srv.Temp).ToString($inv)
    $penaltyStr = ([double]$srv.RepeatPenalty).ToString($inv)
    $argList = @(
        "-m", "`"$modelPath`"",
        "--alias", [string]$active.Id,
        "--host", $bindHost,
        "--port", [string]$port,
        "-ngl", [string]$srv.GpuLayers,
        "-c", [string]$srv.CtxSize,
        "-fa", [string]$srv.FlashAttn,
        "-ctk", [string]$srv.CacheTypeK,
        "-ctv", [string]$srv.CacheTypeV,
        "-np", [string]$srv.Parallel,
        "--temp", $tempStr,
        "--repeat-penalty", $penaltyStr,
        "--jinja"
    )
    $argText = $argList -join " "

    foreach ($lf in @($paths.OutLog, $paths.ErrLog)) {
        $logDir = Split-Path -Parent $lf
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    }

    # 5. 先註冊資源回收掛鉤，再啟動程序（確保任何中斷情況下都不會留下孤兒程序）
    Register-LlamaCleanupHooks -RootDir $RootDir

    $variant = Get-InstalledToolVariant -RootDir $RootDir -ToolKey "llamacpp"
    Write-Status -Level "INFO" -Message "正在啟動 llama-server：$($active.Name)（檔位 $(Get-EffectiveProfileKey -RootDir $RootDir -Config $cfg)、Port $port）"

    $proc = Start-Process -FilePath $paths.Exe -ArgumentList $argText -WorkingDirectory $paths.Dir `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput $paths.OutLog -RedirectStandardError $paths.ErrLog
    $null = $proc.Handle   # 預先快取程序控制代碼，確保程序結束後仍能讀到 ExitCode

    # 6. 立即寫入執行期狀態檔
    Write-JsonData -Path $paths.RuntimeFile -Data @{
        Pid        = [int]$proc.Id
        Host       = $bindHost
        ActualPort = [int]$port
        ModelId    = [string]$active.Id
        Variant    = [string]$variant
        StartedAt  = (Get-Date).ToString("o")
    } -Depth 3
    Clear-LlamaInfoCache

    # 7. 等待模型載入完成（/health 回應 200）
    $timeoutSec = if ($rtCfg.HealthTimeoutSec) { [int]$rtCfg.HealthTimeoutSec } else { 240 }
    $watch      = [System.Diagnostics.Stopwatch]::StartNew()
    $ready      = $false
    $cancelled  = $false
    $exitedCode = $null

    while ($watch.Elapsed.TotalSeconds -lt $timeoutSec) {
        try { $proc.Refresh() } catch {}
        if ($proc.HasExited) { $exitedCode = $proc.ExitCode; break }
        if (Test-LlamaHealth -BindHost $bindHost -Port $port -TimeoutSec 1) { $ready = $true; break }

        Write-Host ("`r  [....] 正在載入模型至記憶體... 已等待 {0:N0} 秒（按 Esc 取消）  " -f $watch.Elapsed.TotalSeconds) -NoNewline -ForegroundColor DarkGray
        for ($i = 0; $i -lt 4; $i++) {
            try {
                if ([Console]::KeyAvailable) {
                    $k = [Console]::ReadKey($true)
                    if ($k.Key -eq [ConsoleKey]::Escape) { $cancelled = $true; break }
                }
            } catch {}
            Start-Sleep -Milliseconds 250
        }
        if ($cancelled) { break }
    }
    Write-Host ""

    if (-not $ready) {
        $errTail = ""
        if (Test-Path -LiteralPath $paths.ErrLog) {
            $errTail = (@(Get-Content -LiteralPath $paths.ErrLog -Tail 12 -ErrorAction SilentlyContinue) -join "`n")
        }
        [void](Stop-LlamaServerBackground -RootDir $RootDir -Quiet)

        if ($cancelled) { throw "已取消啟動 llama-server。" }
        if ($null -ne $exitedCode) {
            throw "llama-server 啟動後異常結束（結束代碼 $exitedCode）。可能原因：VRAM 不足、後端與顯卡驅動不相容或模型檔損毀。`n最後的錯誤輸出：`n$errTail`n完整記錄：$($paths.ErrLog)"
        }
        throw "等待 $timeoutSec 秒仍未就緒，已中止。模型可能過大或 VRAM 不足（可至 [M] 切換較小的硬體檔位或模型）。`n完整記錄：$($paths.ErrLog)"
    }

    # 8. 同步 OpenCode 設定到實際綁定的埠號
    try { Sync-OpenCodeConfig -RootDir $RootDir -ActualPort $port } catch {
        Write-Status -Level "WARN" -Message "OpenCode 設定同步失敗：$($_.Exception.Message)"
    }

    Clear-LlamaInfoCache
    Write-Status -Level "OK" -Message "llama-server 已就緒：http://$(Get-LlamaConnectHost -BindHost $bindHost):$port/v1"
    return (Get-LlamaRuntimeInfo -RootDir $RootDir -NoCache)
}

function global:Restart-LlamaServerBackground {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    Write-Status -Level "INFO" -Message "正在重啟 llama-server 以套用新設定..."
    [void](Stop-LlamaServerBackground -RootDir $RootDir -Quiet)
    return (Start-LlamaServerBackground -RootDir $RootDir)
}

function global:Invoke-LlamaServiceToggle {
    # 主選單 [L]：一鍵切換背景推論服務狀態
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)

    Show-Screen -Subtitle "Llama 服務開關" -RootDir $RootDir

    try {
        $info = Get-LlamaRuntimeInfo -RootDir $RootDir -NoCache
        if ($null -ne $info) {
            Write-Status -Level "INFO" -Message "正在停止 llama-server（PID $($info.Pid)）..."
            [void](Stop-LlamaServerBackground -RootDir $RootDir)
        } else {
            [void](Start-LlamaServerBackground -RootDir $RootDir)
        }
    } catch {
        Write-Status -Level "WARN" -Message $_.Exception.Message
    }

    Wait-UserPause -Message "<< 按任意鍵返回主選單 >>"
}
