# ==============================================================================
# ui_ai_manager.ps1 - 本地端 AI 管理中心（GGUF 模型下載 / 單選啟用 / 編輯 / 刪除 / 四檔 VRAM 參數）
# ==============================================================================

$ErrorActionPreference = "Stop"
$RootDir = if ($env:PORTABLE_DEV_ROOT) { $env:PORTABLE_DEV_ROOT } else { Split-Path -Parent $PSScriptRoot }

Initialize-PortableDirs -RootDir $RootDir

# ==============================================================================
# 前置依賴檢查（llama.cpp 未安裝 / 已安裝但未啟用）
# ==============================================================================

function Test-AiManagerPrerequisite {
    while (-not (Test-ToolInstalled -RootDir $RootDir -ToolKey "llamacpp")) {
        $go = Select-MenuOption -Subtitle "本地端 AI 管理" -RootDir $RootDir `
            -CancelLabel "返回主選單" -CancelDesc "返回可攜式開發環境啟動器主選單" `
            -Options @(@{
                Key = "U"; Label = "前往工具管理中心"; Value = "U"
                Desc = "開啟 [U] 工具管理中心，勾選 llama.cpp 進行安裝（可選 CUDA 12 / CUDA 13 / Vulkan 後端）"
            }) `
            -Header {
                Write-Host ""
                Write-Host "  尚未安裝 llama.cpp 推論引擎！" -ForegroundColor Yellow
                Write-Host "  請先前往 [U] 工具管理中心 安裝 llama.cpp（建議依顯卡選擇 CUDA 12 / 13 或 Vulkan 版本）。" -ForegroundColor Yellow
            }
        if (-not $go) { return $false }
        & (Join-Path $PSScriptRoot "ui_tool_manager.ps1")
    }

    if (Test-ToolEnabled -RootDir $RootDir -ToolKey "llamacpp") { return $true }

    Show-Screen -Subtitle "本地端 AI 管理" -RootDir $RootDir
    Write-Status -Level "WARN" -Message "llama.cpp 已安裝，但目前為停用狀態。"
    if (-not (Confirm-CursorYesNo -Prompt "是否立即啟用 llama.cpp 並繼續？" -DefaultYes $true)) { return $false }
    Set-ToolState -RootDir $RootDir -ToolKey "llamacpp" -Enabled $true
    Clear-LlamaInfoCache
    return $true
}

# ==============================================================================
# 模型檔案與設定輔助
# ==============================================================================

function Get-ModelPath {
    param([hashtable]$Model, [switch]$Partial)
    $dir = Get-ModelsDir -RootDir $RootDir
    if ($Partial) { return (Join-Path $dir "_cache\$($Model.FileName).tmp") }
    return (Join-Path $dir $Model.FileName)
}

# 回傳檔案大小（bytes），不存在或為空檔則回傳 0
function Get-FileSize {
    param([string]$Path)
    if (Test-Path -LiteralPath $Path) { return (Get-Item -LiteralPath $Path).Length }
    return 0
}

function Format-GigaBytes {
    param([double]$Bytes)
    return ("{0:N1} GB" -f ($Bytes / 1GB))
}

function Find-Model {
    param($Config, [string]$ModelId)
    return (@($Config.Models | Where-Object { $_.Id -eq $ModelId }) | Select-Object -First 1)
}

function Save-ModelsAndSync {
    param($Config)
    Save-ModelsConfig -RootDir $RootDir -Config $Config
    try { Sync-OpenCodeConfig -RootDir $RootDir } catch {
        Write-Status -Level "WARN" -Message "OpenCode 設定同步失敗：$($_.Exception.Message)"
    }
    Clear-LlamaInfoCache
}

function Restart-LlamaQuietly {
    try { [void](Restart-LlamaServerBackground -RootDir $RootDir) } catch {
        Write-Status -Level "ERR" -Message "重啟 llama-server 失敗：$($_.Exception.Message)"
    }
}

function Get-ModelRecords {
    $cfg     = Get-ModelsConfig -RootDir $RootDir
    $running = Get-LlamaRuntimeInfo -RootDir $RootDir
    foreach ($m in $cfg.Models) {
        $isActive = ($m.Id -eq $cfg.ActiveModelId)
        $size     = Get-FileSize (Get-ModelPath -Model $m)
        $partSize = if ($size -eq 0) { Get-FileSize (Get-ModelPath -Model $m -Partial) } else { 0 }

        $state, $color = if ($size -gt 0 -and $isActive) {
                             $(if ($running -and $running.ModelId -eq $m.Id) { "使用中·運行" } else { "使用中" }), "Green"
                         } elseif ($size -gt 0)   { "已下載", "Cyan" }
                         elseif ($partSize -gt 0) { "下載中斷", "Yellow" }
                         else                     { "未下載", "DarkGray" }
        $sizeText = if ($size + $partSize -gt 0) { Format-GigaBytes ($size + $partSize) } else { "-" }

        @{
            Id    = [string]$m.Id
            Desc  = [string]$m.Desc
            Cells = @(
                @{ Text = "$(if ($isActive) { '●' } else { '○' }) $($m.Name)"; Color = $(if ($isActive) { "Green" } else { "White" }) }
                @{ Text = $state;    Color = $color }
                @{ Text = $sizeText; Color = "Gray" }
            )
        }
    }
}

# ==============================================================================
# 核心功能：下載 / 啟用、新增、編輯、刪除、切換檔位
# ==============================================================================

function Set-ActiveModel {
    # 嚴格單選互斥啟用：更新 models.json、同步 opencode.json，運行中則平滑重啟切換模型
    param([hashtable]$Model)
    $cfg = Get-ModelsConfig -RootDir $RootDir
    $cfg.ActiveModelId = [string]$Model.Id
    Save-ModelsAndSync -Config $cfg
    Write-Status -Level "OK" -Message "已啟用模型：$($Model.Name)"

    if (Test-LlamaServerRunning -RootDir $RootDir) { Restart-LlamaQuietly }
    else { Write-Status -Level "INFO" -Message "可於主選單按 [L] 啟動推論服務。" }
}

# 下載模型；成功後若尚無啟用模型則直接啟用，否則詢問是否啟用
function Invoke-ModelDownload {
    param([hashtable]$Model, [bool]$DefaultActivate = $true)
    try {
        $null = Invoke-ResumableDownload -Url $Model.Url -DestinationDir (Get-ModelsDir -RootDir $RootDir) -FileName $Model.FileName -DisplayName $Model.Name
        $size = Get-FileSize (Get-ModelPath -Model $Model)
        if ($size -eq 0) { throw "下載完成後找不到模型檔案。" }
        Write-Status -Level "OK" -Message "$($Model.Name) 下載完成（$(Format-GigaBytes $size)）。"
    } catch {
        Write-Status -Level "ERR" -Message $_.Exception.Message
        return
    }
    $cfg = Get-ModelsConfig -RootDir $RootDir
    if ([string]::IsNullOrWhiteSpace($cfg.ActiveModelId) -or
        (Confirm-CursorYesNo -Prompt "是否立即啟用「$($Model.Name)」？" -DefaultYes $DefaultActivate)) {
        Set-ActiveModel -Model $Model
    }
}

function Invoke-ModelPrimaryAction {
    param([string]$ModelId)
    $cfg   = Get-ModelsConfig -RootDir $RootDir
    $model = Find-Model $cfg $ModelId
    if (-not $model) { return }

    Show-Screen -Subtitle "本地端 AI 管理" -RootDir $RootDir
    if ((Get-FileSize (Get-ModelPath -Model $model)) -eq 0) { Invoke-ModelDownload -Model $model }
    elseif ($cfg.ActiveModelId -eq $model.Id) { Write-Status -Level "INFO" -Message "「$($model.Name)」已是目前啟用的模型。" }
    else { Set-ActiveModel -Model $model }
    Wait-UserPause
}

function Invoke-ModelAddCustom {
    Show-Screen -Subtitle "新增自訂模型" -RootDir $RootDir
    Write-Host "  請輸入 GGUF 模型的直連下載網址（Hugging Face 的 /blob/ 網址會自動轉為 /resolve/）。" -ForegroundColor Gray
    Write-Host "  直接按 Enter 留空即取消。" -ForegroundColor DarkGray
    Write-Host ""

    $url = (Read-Host "  GGUF 網址").Trim() -replace '(huggingface\.co/[^/]+/[^/]+)/blob/', '$1/resolve/'
    $fileName = ([System.Uri]::UnescapeDataString((($url -split '[?#]')[0].TrimEnd('/') -split '/')[-1])) -replace '[\\/:*?"<>|]', '_'
    $cfg = Get-ModelsConfig -RootDir $RootDir

    $err = if (-not $url) { "已取消。" }
           elseif ($url -notmatch '^https?://') { "網址必須以 http:// 或 https:// 開頭。" }
           elseif ($fileName -notmatch '\.gguf$') { "網址結尾必須是 .gguf 檔案（解析到的檔名：$fileName）。" }
           elseif (@($cfg.Models | Where-Object { $_.FileName -ieq $fileName }).Count -gt 0) { "清單中已有相同檔名的模型：$fileName" }
    if ($err) {
        Write-Status -Level $(if ($url) { "ERR" } else { "SKIP" }) -Message $err
        Wait-UserPause
        return
    }

    $defName = [System.IO.Path]::GetFileNameWithoutExtension($fileName)
    $name = (Read-Host "  顯示名稱（預設：$defName）").Trim()
    if (-not $name) { $name = $defName }
    $desc = (Read-Host "  說明（可留空）").Trim()
    if (-not $desc) { $desc = "自訂模型" }

    $baseId = ($name.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    if (-not $baseId) { $baseId = "custom-model" }
    $id = $baseId
    for ($n = 2; Find-Model $cfg $id; $n++) { $id = "$baseId-$n" }

    $newModel = @{ Id = $id; Name = $name; Desc = $desc; FileName = $fileName; Url = $url }
    $cfg.Models = @($cfg.Models) + @($newModel)
    Save-ModelsConfig -RootDir $RootDir -Config $cfg
    Write-Status -Level "OK" -Message "已加入清單並永久記憶：$name"
    Write-Host ""

    Invoke-ModelDownload -Model $newModel -DefaultActivate $false
    Wait-UserPause
}

function Invoke-ModelEditInfo {
    param([string]$ModelId)
    $cfg   = Get-ModelsConfig -RootDir $RootDir
    $model = Find-Model $cfg $ModelId
    if (-not $model) { return }

    Show-Screen -Subtitle "修改名稱與說明" -RootDir $RootDir
    Write-Host "  目前名稱：$($model.Name)" -ForegroundColor Cyan
    Write-Host "  目前說明：$($model.Desc)" -ForegroundColor Cyan
    Write-Host "  （直接按 Enter 代表保留原內容）" -ForegroundColor DarkGray
    Write-Host ""

    $newName = (Read-Host "  新名稱").Trim()
    $newDesc = (Read-Host "  新說明").Trim()
    if ($newName) { $model.Name = $newName }
    if ($newDesc) { $model.Desc = $newDesc }

    Save-ModelsAndSync -Config $cfg
    Write-Status -Level "OK" -Message "已更新並寫回 models.json。"
    Wait-UserPause
}

function Invoke-ModelDelete {
    param([string]$ModelId)
    $cfg   = Get-ModelsConfig -RootDir $RootDir
    $model = Find-Model $cfg $ModelId
    if (-not $model) { return }

    $modelName = [string]$model.Name
    $mode = Select-MenuOption -Subtitle "刪除模型" -RootDir $RootDir -Options @(
        @{ Key = "1"; Label = "僅刪除模型檔案"; Value = "FILE"
           Desc = "刪除 .gguf 與未完成的暫存檔，保留清單紀錄（之後可隨時重新下載）" }
        @{ Key = "2"; Label = "徹底刪除檔案與清單紀錄"; Value = "ALL"
           Desc = "刪除檔案並從 models.json 移除此模型（自訂網址記憶也會一併消失）" }
    ) -Header {
        Write-Host ""
        Write-Host "  即將刪除：$modelName" -ForegroundColor Yellow
    }
    if (-not $mode) { return }

    Show-Screen -Subtitle "刪除模型" -RootDir $RootDir
    $wasActive = ($cfg.ActiveModelId -eq $model.Id)
    if ($wasActive -and $null -ne (Get-LlamaRuntimeInfo -RootDir $RootDir -NoCache)) {
        Write-Status -Level "INFO" -Message "此為啟用中模型，先停止背景推論服務以解除檔案鎖定..."
        [void](Stop-LlamaServerBackground -RootDir $RootDir)
    }

    try {
        $filePath = Get-ModelPath -Model $model
        if (Test-Path -LiteralPath $filePath) { Remove-Item -LiteralPath $filePath -Force -ErrorAction Stop }
        $tmpPath = Get-ModelPath -Model $model -Partial
        Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        $cacheDir = Split-Path -Parent $tmpPath
        if ((Test-Path -LiteralPath $cacheDir) -and -not (Get-ChildItem -LiteralPath $cacheDir -Force -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $cacheDir -Force -ErrorAction SilentlyContinue
        }
        Write-Status -Level "OK" -Message "已刪除模型檔案：$($model.FileName)"
    } catch {
        Write-Status -Level "ERR" -Message "刪除檔案失敗：$($_.Exception.Message)"
        Wait-UserPause
        return
    }

    if ($mode -eq "ALL") {
        $cfg.Models = @($cfg.Models | Where-Object { $_.Id -ne $model.Id })
        Write-Status -Level "OK" -Message "已從清單移除：$modelName"
    }
    if ($wasActive) { $cfg.ActiveModelId = "" }
    Save-ModelsAndSync -Config $cfg
    Wait-UserPause
}

function Invoke-ProfileCycle {
    # 在 8G / 8~16G / 16~24G / 大於 24G 四檔之間一鍵切換
    $cfg  = Get-ModelsConfig -RootDir $RootDir
    $keys = @(Get-VramProfileKeys -RootDir $RootDir)
    $next = $keys[([Array]::IndexOf($keys, [string]$cfg.ActiveProfileKey) + 1) % $keys.Count]
    $prof = Get-VramProfile -RootDir $RootDir -ProfileKey $next

    $cfg.ActiveProfileKey = $next
    foreach ($k in "GpuLayers", "CtxSize", "OutputLimit", "FlashAttn", "CacheTypeK", "CacheTypeV", "Parallel", "Temp", "RepeatPenalty") {
        $cfg.ServerConfig[$k] = $prof[$k]
    }
    Save-ModelsAndSync -Config $cfg

    if (-not (Test-LlamaServerRunning -RootDir $RootDir)) { return }
    Show-Screen -Subtitle "本地端 AI 管理" -RootDir $RootDir
    Write-Status -Level "OK" -Message "已切換至檔位 $($prof.Label)。"
    if (Confirm-CursorYesNo -Prompt "推論服務運行中，是否立即重啟以套用新參數？" -DefaultYes $true) {
        Restart-LlamaQuietly
        Wait-UserPause
    }
}

# ==============================================================================
# 主視圖
# ==============================================================================

if (-not (Test-AiManagerPrerequisite)) { return }

Invoke-InteractiveMenu -Subtitle "本地端 AI 管理" -RootDir $RootDir `
    -ItemsProvider { Get-ModelRecords } -PageSize 10 `
    -Columns @(@{ Title = "模型名稱"; Width = 60 }, @{ Title = "狀態"; Width = 14 }, @{ Title = "大小"; Width = 0 }) `
    -Hint "  操作：[↑/↓] 移動  [Enter] 下載/啟用  [E] 編輯  [Del] 刪除" `
    -Buttons @(
        @{
            Key = "N"; Label = "新增自訂模型網址"
            Desc = "輸入 GGUF 直連網址、名稱與說明，永久記憶於 Models\models.json 並立即下載"
            Action = { Invoke-ModelAddCustom }
        }
        @{
            Key = "P"; Label = "切換硬體 VRAM 參數檔位"
            Desc = "在 8G / 8~16G / 16~24G / 大於 24G 四檔之間循環切換（影響 -ngl、上下文長度與 KV 快取量化）"
            Action = { Invoke-ProfileCycle }
        }
        (New-ExitButton)
    ) `
    -OnKey {
        param($keyInfo, $focused, $picked)
        if (-not $focused) { return $null }
        switch ($keyInfo.Key) {
            { $_ -in [ConsoleKey]::Enter, [ConsoleKey]::Spacebar } { Invoke-ModelPrimaryAction -ModelId $focused.Id; return "DONE" }
            ([ConsoleKey]::E)      { Invoke-ModelEditInfo -ModelId $focused.Id; return "DONE" }
            ([ConsoleKey]::Delete) { Invoke-ModelDelete -ModelId $focused.Id; return "DONE" }
        }
        return $null
    } `
    -Header {
        $cfg  = Get-ModelsConfig -RootDir $RootDir
        $dash = Get-LlamaDashboardInfo -RootDir $RootDir
        $prof = Get-VramProfile -RootDir $RootDir -ProfileKey $cfg.ActiveProfileKey
        $srv  = $cfg.ServerConfig
        Write-InfoLine -Label "Llama 位址" -Value $dash.AddressText -Color $dash.AddressColor
        Write-InfoLine -Label "硬體檔位" -Value $prof.Label `
            -Note "(-ngl $($srv.GpuLayers)  -c $($srv.CtxSize)  -fa $($srv.FlashAttn)  KV $($srv.CacheTypeK)/$($srv.CacheTypeV)  -np $($srv.Parallel)  temp $($srv.Temp))"
        Write-Host (Get-LineDivider) -ForegroundColor DarkCyan
    }
