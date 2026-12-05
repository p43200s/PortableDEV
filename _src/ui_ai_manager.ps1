# ==============================================================================
# ui_ai_manager.ps1 - 本地端 AI 管理中心（GGUF 模型下載 / 單選啟用 / 編輯 / 刪除 / 四檔 VRAM 參數）
# ==============================================================================

$ErrorActionPreference = "Stop"
$RootDir = if ($env:PORTABLE_DEV_ROOT) { $env:PORTABLE_DEV_ROOT } else { Split-Path -Parent $PSScriptRoot }

Initialize-PortableDirs -RootDir $RootDir

# ==============================================================================
# 3.1 前置依賴防呆檢查（llama.cpp 未安裝 / 已安裝但未啟用）
# ==============================================================================

function Test-AiManagerPrerequisite {
    while ($true) {
        if (Test-ToolInstalled -RootDir $RootDir -ToolKey "llamacpp") {
            if (Test-ToolEnabled -RootDir $RootDir -ToolKey "llamacpp") { return $true }

            Clear-Host
            Show-Header -Subtitle "本地端 AI 管理" -RootDir $RootDir
            Write-Host ""
            Write-Status -Level "WARN" -Message "llama.cpp 已安裝，但目前為停用狀態。"
            if (Confirm-CursorYesNo -Prompt "是否立即啟用 llama.cpp 並繼續？" -DefaultYes $true) {
                Set-ToolState -RootDir $RootDir -ToolKey "llamacpp" -Enabled $true
                Clear-LlamaInfoCache
                return $true
            }
            return $false
        }

        $go = @{ ToU = $false }
        $items = @(
            @{
                Key     = "U"
                Label   = "前往工具管理中心"
                Desc    = "開啟 [U] 工具管理中心，勾選 llama.cpp 進行安裝（可選 CUDA 12 / CUDA 13 / Vulkan 後端）"
                Action  = { $go.ToU = $true; return "EXIT" }.GetNewClosure()
                NoPause = $true
            }
        )
        $footer = @(
            @{ Key = "0"; Label = "返回主選單"; Desc = "返回可攜式開發環境啟動器主選單"; Action = { return "RETURN" }; NoPause = $true }
        )
        Invoke-InteractiveMenu `
            -SelectionMode "Single" `
            -Subtitle "本地端 AI 管理" `
            -Items $items `
            -ActionButtons $footer `
            -RootDir $RootDir `
            -RenderHeaderExtra {
                Write-Host ""
                Write-Host "  尚未安裝 llama.cpp 推論引擎！" -ForegroundColor Yellow
                Write-Host "  請先前往 [U] 工具管理中心 安裝 llama.cpp（建議依顯卡選擇 CUDA 12 / 13 或 Vulkan 版本）。" -ForegroundColor Yellow
            }

        if (-not $go.ToU) { return $false }
        & (Join-Path $PSScriptRoot "ui_updater.ps1")
    }
}

# ==============================================================================
# 模型狀態與檔案輔助
# ==============================================================================

function Get-ModelFilePath {
    param([hashtable]$Model)
    return (Join-Path (Get-ModelsDir -RootDir $RootDir) $Model.FileName)
}

function Test-ModelDownloaded {
    param([hashtable]$Model)
    $p = Get-ModelFilePath -Model $Model
    return ((Test-Path -LiteralPath $p) -and ((Get-Item -LiteralPath $p).Length -gt 0))
}

function Test-ModelPartial {
    param([hashtable]$Model)
    $t = Join-Path (Get-ModelsDir -RootDir $RootDir) "_cache\$($Model.FileName).tmp"
    return ((Test-Path -LiteralPath $t) -and ((Get-Item -LiteralPath $t).Length -gt 0))
}

function Format-GigaBytes {
    param([double]$Bytes)
    return ("{0:N1} GB" -f ($Bytes / 1GB))
}

function Get-ModelRecords {
    $cfg = Get-ModelsConfig -RootDir $RootDir
    $running = Get-LlamaRuntimeInfo -RootDir $RootDir
    $records = @()
    $primaryAction = ${function:Invoke-ModelPrimaryAction}
    foreach ($m in $cfg.Models) {
        $downloaded = Test-ModelDownloaded -Model $m
        $isActive   = ($m.Id -eq $cfg.ActiveModelId)
        $partial    = (-not $downloaded) -and (Test-ModelPartial -Model $m)

        $stateText  = "未下載"
        $color      = "DarkGray"
        $sizeText   = "-"
        if ($downloaded) {
            $sizeText = Format-GigaBytes -Bytes ((Get-Item -LiteralPath (Get-ModelFilePath -Model $m)).Length)
            if ($isActive) {
                $isServing = ($null -ne $running -and $running.ModelId -eq $m.Id)
                $stateText = if ($isServing) { "使用中·運行" } else { "使用中" }
                $color     = "Green"
            } else {
                $stateText = "已下載"
                $color     = "Cyan"
            }
        } elseif ($partial) {
            $partBytes = (Get-Item -LiteralPath (Join-Path (Get-ModelsDir -RootDir $RootDir) "_cache\$($m.FileName).tmp")).Length
            $sizeText  = Format-GigaBytes -Bytes $partBytes
            $stateText = "下載中斷"
            $color     = "Yellow"
        }

        $mid = [string]$m.Id
        $records += @{
            Id         = $mid
            Name       = [string]$m.Name
            Desc       = [string]$m.Desc
            FileName   = [string]$m.FileName
            Url        = [string]$m.Url
            Downloaded = $downloaded
            IsActive   = $isActive
            StateText  = $stateText
            Color      = $color
            SizeText   = $sizeText
            # 選單引擎在模組範圍內執行 Action：[scriptblock]::Create 產生的未繫結區塊會綁到模組範圍而找不到本檔函式，
            # 故改為擷取函式本體的參照（繫結於本檔的 session state），再以 closure 帶入模型 Id
            Action     = { & $primaryAction -ModelId $mid }.GetNewClosure()
            NoPause    = $true
        }
    }
    return $records
}

function Get-ModelById {
    param([string]$ModelId)
    $cfg = Get-ModelsConfig -RootDir $RootDir
    return (@($cfg.Models | Where-Object { $_.Id -eq $ModelId }) | Select-Object -First 1)
}

# ==============================================================================
# 3.3 核心功能：下載 / 啟用、新增、編輯、刪除、切換檔位
# ==============================================================================

function Invoke-ModelDownload {
    param([hashtable]$Model)
    $modelsDir = Get-ModelsDir -RootDir $RootDir
    try {
        $null = Invoke-ResumableDownload -Url $Model.Url -DestinationDir $modelsDir -FileName $Model.FileName -DisplayName $Model.Name
        if (-not (Test-ModelDownloaded -Model $Model)) { throw "下載完成後找不到模型檔案。" }
        Write-Status -Level "OK" -Message "$($Model.Name) 下載完成（$(Format-GigaBytes -Bytes ((Get-Item -LiteralPath (Get-ModelFilePath -Model $Model)).Length))）。"
        return $true
    } catch {
        Write-Status -Level "ERR" -Message $_.Exception.Message
        return $false
    }
}

function Set-ActiveModel {
    # 嚴格單選互斥啟用：更新 models.json、同步 opencode.json，運行中則平滑重啟切換模型
    param([hashtable]$Model)

    $cfg = Get-ModelsConfig -RootDir $RootDir
    $cfg.ActiveModelId = [string]$Model.Id
    Save-ModelsConfig -RootDir $RootDir -Config $cfg
    Clear-LlamaInfoCache
    Write-Status -Level "OK" -Message "已啟用模型：$($Model.Name)"

    try { Sync-OpenCodeConfig -RootDir $RootDir } catch {
        Write-Status -Level "WARN" -Message "OpenCode 設定同步失敗：$($_.Exception.Message)"
    }

    if (Test-LlamaServerRunning -RootDir $RootDir) {
        try { [void](Restart-LlamaServerBackground -RootDir $RootDir) } catch {
            Write-Status -Level "ERR" -Message "重啟 llama-server 失敗：$($_.Exception.Message)"
        }
    } else {
        Write-Status -Level "INFO" -Message "可於主選單按 [L] 啟動推論服務。"
    }
}

function Invoke-ModelPrimaryAction {
    param([string]$ModelId)

    $model = Get-ModelById -ModelId $ModelId
    if (-not $model) { return }

    Clear-Host
    Show-Header -Subtitle "本地端 AI 管理" -RootDir $RootDir
    Write-Host ""

    $cfg = Get-ModelsConfig -RootDir $RootDir
    if (-not (Test-ModelDownloaded -Model $model)) {
        if (-not (Invoke-ModelDownload -Model $model)) { Wait-UserPause; return }
        if ([string]::IsNullOrWhiteSpace($cfg.ActiveModelId)) {
            Set-ActiveModel -Model $model
        } elseif (Confirm-CursorYesNo -Prompt "是否立即啟用「$($model.Name)」？" -DefaultYes $true) {
            Set-ActiveModel -Model $model
        }
        Wait-UserPause
        return
    }

    if ($cfg.ActiveModelId -eq $model.Id) {
        Write-Status -Level "INFO" -Message "「$($model.Name)」已是目前啟用的模型。"
        Wait-UserPause
        return
    }

    Set-ActiveModel -Model $model
    Wait-UserPause
}

function ConvertTo-ModelFileName {
    param([string]$Url)
    $u = $Url.Trim()
    $path = ($u -split '[?#]')[0]
    $leaf = [System.Uri]::UnescapeDataString(($path.TrimEnd('/') -split '/')[-1])
    $leaf = ($leaf -replace '[\\/:*?"<>|]', '_')
    return $leaf
}

function ConvertTo-ModelSlug {
    param([string]$Text)
    $slug = ($Text.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    if ([string]::IsNullOrWhiteSpace($slug)) { $slug = "custom-model" }
    return $slug
}

function Invoke-ModelAddCustom {
    Clear-Host
    Show-Header -Subtitle "新增自訂模型" -RootDir $RootDir
    Write-Host ""
    Write-Host "  請輸入 GGUF 模型的直連下載網址（Hugging Face 的 /blob/ 網址會自動轉為 /resolve/）。" -ForegroundColor Gray
    Write-Host "  直接按 Enter 留空即取消。" -ForegroundColor DarkGray
    Write-Host ""

    $url = (Read-Host "  GGUF 網址").Trim()
    if ([string]::IsNullOrWhiteSpace($url)) { Write-Status -Level "SKIP" -Message "已取消。"; Wait-UserPause; return }

    $url = $url -replace '(huggingface\.co/[^/]+/[^/]+)/blob/', '$1/resolve/'
    if ($url -notmatch '^https?://') { Write-Status -Level "ERR" -Message "網址必須以 http:// 或 https:// 開頭。"; Wait-UserPause; return }

    $fileName = ConvertTo-ModelFileName -Url $url
    if ($fileName -notmatch '\.gguf$') {
        Write-Status -Level "ERR" -Message "網址結尾必須是 .gguf 檔案（解析到的檔名：$fileName）。"
        Wait-UserPause
        return
    }

    $cfg = Get-ModelsConfig -RootDir $RootDir
    if (@($cfg.Models | Where-Object { $_.FileName -ieq $fileName }).Count -gt 0) {
        Write-Status -Level "WARN" -Message "清單中已有相同檔名的模型：$fileName"
        Wait-UserPause
        return
    }

    $defName = [System.IO.Path]::GetFileNameWithoutExtension($fileName)
    $name = (Read-Host "  顯示名稱（預設：$defName）").Trim()
    if ([string]::IsNullOrWhiteSpace($name)) { $name = $defName }
    $desc = (Read-Host "  說明（可留空）").Trim()
    if ([string]::IsNullOrWhiteSpace($desc)) { $desc = "自訂模型" }

    $baseId = ConvertTo-ModelSlug -Text $name
    $id = $baseId
    $n  = 2
    while (@($cfg.Models | Where-Object { $_.Id -eq $id }).Count -gt 0) { $id = "$baseId-$n"; $n++ }

    $newModel = @{ Id = $id; Name = $name; Desc = $desc; FileName = $fileName; Url = $url }
    $cfg.Models = @($cfg.Models) + @($newModel)
    Save-ModelsConfig -RootDir $RootDir -Config $cfg
    Write-Status -Level "OK" -Message "已加入清單並永久記憶：$name"
    Write-Host ""

    if (Invoke-ModelDownload -Model $newModel) {
        if ([string]::IsNullOrWhiteSpace($cfg.ActiveModelId)) {
            Set-ActiveModel -Model $newModel
        } elseif (Confirm-CursorYesNo -Prompt "是否立即啟用「$name」？" -DefaultYes $false) {
            Set-ActiveModel -Model $newModel
        }
    }
    Wait-UserPause
}

function Invoke-ModelEditInfo {
    param([string]$ModelId)

    $cfg   = Get-ModelsConfig -RootDir $RootDir
    $model = @($cfg.Models | Where-Object { $_.Id -eq $ModelId }) | Select-Object -First 1
    if (-not $model) { return }

    Clear-Host
    Show-Header -Subtitle "修改名稱與說明" -RootDir $RootDir
    Write-Host ""
    Write-Host "  目前名稱：$($model.Name)" -ForegroundColor Cyan
    Write-Host "  目前說明：$($model.Desc)" -ForegroundColor Cyan
    Write-Host "  （直接按 Enter 代表保留原內容）" -ForegroundColor DarkGray
    Write-Host ""

    $newName = (Read-Host "  新名稱").Trim()
    $newDesc = (Read-Host "  新說明").Trim()
    if (-not [string]::IsNullOrWhiteSpace($newName)) { $model.Name = $newName }
    if (-not [string]::IsNullOrWhiteSpace($newDesc)) { $model.Desc = $newDesc }

    Save-ModelsConfig -RootDir $RootDir -Config $cfg
    try { Sync-OpenCodeConfig -RootDir $RootDir } catch {}
    Clear-LlamaInfoCache
    Write-Status -Level "OK" -Message "已更新並寫回 models.json。"
    Wait-UserPause
}

function Invoke-ModelDelete {
    param([string]$ModelId)

    $cfg   = Get-ModelsConfig -RootDir $RootDir
    $model = @($cfg.Models | Where-Object { $_.Id -eq $ModelId }) | Select-Object -First 1
    if (-not $model) { return }

    $choice = @{ Mode = "" }
    $items = @(
        @{
            Key = "1"; Label = "僅刪除模型檔案"
            Desc = "刪除 .gguf 與未完成的暫存檔，保留清單紀錄（之後可隨時重新下載）"
            Action = { $choice.Mode = "FILE"; return "EXIT" }.GetNewClosure(); NoPause = $true
        }
        @{
            Key = "2"; Label = "徹底刪除檔案與清單紀錄"
            Desc = "刪除檔案並從 models.json 移除此模型（自訂網址記憶也會一併消失）"
            Action = { $choice.Mode = "ALL"; return "EXIT" }.GetNewClosure(); NoPause = $true
        }
    )
    $footer = @(
        @{ Key = "0"; Label = "取消"; Desc = "不做任何刪除"; Action = { return "RETURN" }; NoPause = $true }
    )
    $modelName = [string]$model.Name
    Invoke-InteractiveMenu `
        -SelectionMode "Single" `
        -Subtitle "刪除模型" `
        -Items $items `
        -ActionButtons $footer `
        -RootDir $RootDir `
        -RenderHeaderExtra {
            Write-Host ""
            Write-Host "  即將刪除：$modelName" -ForegroundColor Yellow
        }
    if (-not $choice.Mode) { return }

    Clear-Host
    Show-Header -Subtitle "刪除模型" -RootDir $RootDir
    Write-Host ""

    $wasActive = ($cfg.ActiveModelId -eq $model.Id)
    if ($wasActive) {
        $running = Get-LlamaRuntimeInfo -RootDir $RootDir -NoCache
        if ($null -ne $running) {
            Write-Status -Level "INFO" -Message "此為啟用中模型，先停止背景推論服務以解除檔案鎖定..."
            [void](Stop-LlamaServerBackground -RootDir $RootDir)
        }
    }

    try {
        $filePath = Get-ModelFilePath -Model $model
        if (Test-Path -LiteralPath $filePath) { Remove-Item -LiteralPath $filePath -Force -ErrorAction Stop }
        $tmpPath = Join-Path (Get-ModelsDir -RootDir $RootDir) "_cache\$($model.FileName).tmp"
        if (Test-Path -LiteralPath $tmpPath) { Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue }
        $cacheDir = Join-Path (Get-ModelsDir -RootDir $RootDir) "_cache"
        if ((Test-Path -LiteralPath $cacheDir) -and $null -eq (Get-ChildItem -LiteralPath $cacheDir -Force -ErrorAction SilentlyContinue | Select-Object -First 1)) {
            Remove-Item -LiteralPath $cacheDir -Force -ErrorAction SilentlyContinue
        }
        Write-Status -Level "OK" -Message "已刪除模型檔案：$($model.FileName)"
    } catch {
        Write-Status -Level "ERR" -Message "刪除檔案失敗：$($_.Exception.Message)"
        Wait-UserPause
        return
    }

    if ($choice.Mode -eq "ALL") {
        $cfg.Models = @($cfg.Models | Where-Object { $_.Id -ne $model.Id })
        Write-Status -Level "OK" -Message "已從清單移除：$($model.Name)"
    }
    if ($wasActive) { $cfg.ActiveModelId = "" }
    Save-ModelsConfig -RootDir $RootDir -Config $cfg
    try { Sync-OpenCodeConfig -RootDir $RootDir } catch {}
    Clear-LlamaInfoCache
    Wait-UserPause
}

function Invoke-ProfileCycle {
    # 在 8G / 8~16G / 16~24G / 大於 24G 四檔之間一鍵切換
    $cfg  = Get-ModelsConfig -RootDir $RootDir
    $keys = @(Get-VramProfileKeys -RootDir $RootDir)
    $idx  = [Array]::IndexOf($keys, [string]$cfg.ActiveProfileKey)
    $next = $keys[(($idx + 1) % $keys.Count)]
    $prof = Get-VramProfile -RootDir $RootDir -ProfileKey $next

    $cfg.ActiveProfileKey = $next
    $cfg.ServerConfig.GpuLayers  = [int]$prof.GpuLayers
    $cfg.ServerConfig.CtxSize    = [int]$prof.CtxSize
    $cfg.ServerConfig.FlashAttn  = [string]$prof.FlashAttn
    $cfg.ServerConfig.CacheTypeK = [string]$prof.CacheTypeK
    $cfg.ServerConfig.CacheTypeV = [string]$prof.CacheTypeV
    $cfg.ServerConfig.Parallel   = [int]$prof.Parallel
    $cfg.ServerConfig.Temp       = [double]$prof.Temp
    Save-ModelsConfig -RootDir $RootDir -Config $cfg
    Clear-LlamaInfoCache

    if (Test-LlamaServerRunning -RootDir $RootDir) {
        Clear-Host
        Show-Header -Subtitle "本地端 AI 管理" -RootDir $RootDir
        Write-Host ""
        Write-Status -Level "OK" -Message "已切換至檔位 $($prof.Label)。"
        if (Confirm-CursorYesNo -Prompt "推論服務運行中，是否立即重啟以套用新參數？" -DefaultYes $true) {
            try { [void](Restart-LlamaServerBackground -RootDir $RootDir) } catch {
                Write-Status -Level "ERR" -Message "重啟 llama-server 失敗：$($_.Exception.Message)"
            }
            Wait-UserPause
        }
    }
}

# ==============================================================================
# 主視圖
# ==============================================================================

if (-not (Test-AiManagerPrerequisite)) { return }

$global:PortableAiModelView = @()

$itemsProvider = {
    $global:PortableAiModelView = @(Get-ModelRecords)
    return $global:PortableAiModelView
}

$focusedModelId = {
    param($globalIdx)
    if ($globalIdx -ge 0 -and $globalIdx -lt $global:PortableAiModelView.Count) { return [string]$global:PortableAiModelView[$globalIdx].Id }
    return $null
}

$customKeys = {
    param($keyInfo, $currGlobalIdx, $pickedArr)
    $id = & $focusedModelId $currGlobalIdx

    if ($keyInfo.Key -eq [ConsoleKey]::Spacebar -and $id) {
        Invoke-ModelPrimaryAction -ModelId $id
        return "RETURN_REFRESH"
    }
    if ($keyInfo.Key -eq [ConsoleKey]::E -and $id) {
        Invoke-ModelEditInfo -ModelId $id
        return "RETURN_REFRESH"
    }
    if ($keyInfo.Key -eq [ConsoleKey]::Delete -and $id) {
        Invoke-ModelDelete -ModelId $id
        return "RETURN_REFRESH"
    }
    return $null
}

$actionButtons = @(
    @{
        Key = "N"; Label = "新增自訂模型網址"
        Desc = "輸入 GGUF 直連網址、名稱與說明，永久記憶於 Models\models.json 並立即下載"
        Action = { Invoke-ModelAddCustom }; NoPause = $true
    }
    @{
        Key = "P"; Label = "切換硬體 VRAM 參數檔位"
        Desc = "在 8G / 8~16G / 16~24G / 大於 24G 四檔之間循環切換（影響 -ngl、上下文長度與 KV 快取量化）"
        Action = { Invoke-ProfileCycle }; NoPause = $true
    }
    @{
        Key = "0"; Label = "返回主選單"
        Desc = "返回可攜式開發環境啟動器主選單"
        Action = { return "RETURN" }; NoPause = $true
    }
)

Invoke-InteractiveMenu `
    -SelectionMode "Single" `
    -Subtitle "本地端 AI 管理" `
    -ItemsProvider $itemsProvider `
    -ActionButtons $actionButtons `
    -CustomKeyHandler $customKeys `
    -RootDir $RootDir `
    -HintText "  操作：[↑/↓] 移動  [Enter/Space] 下載或啟用  [E] 編輯  [Del] 刪除  [N] 新增  [P] 切換檔位  [0] 返回" `
    -RenderHeaderExtra {
        $cfg  = Get-ModelsConfig -RootDir $RootDir
        $dash = Get-LlamaDashboardInfo -RootDir $RootDir
        $div  = Get-LineDivider
        $prof = Get-VramProfile -RootDir $RootDir -ProfileKey $cfg.ActiveProfileKey
        $srv  = $cfg.ServerConfig

        Write-Host "  Llama 位址 ：" -NoNewline -ForegroundColor DarkCyan
        Write-Host $dash.AddressText -ForegroundColor $dash.AddressColor
        Write-Host "  硬體檔位   ：" -NoNewline -ForegroundColor DarkCyan
        Write-Host "$($prof.Label)" -NoNewline -ForegroundColor White
        Write-Host "  (-ngl $($srv.GpuLayers)  -c $($srv.CtxSize)  -fa $($srv.FlashAttn)  KV $($srv.CacheTypeK)/$($srv.CacheTypeV)  -np $($srv.Parallel)  temp $($srv.Temp))" -ForegroundColor Gray
        Write-Host $div -ForegroundColor DarkCyan
        Write-Host ("    " + (Format-PadRight "模型名稱" 40) + (Format-PadRight "狀態" 14) + (Format-PadRight "大小" 10) + "說明") -ForegroundColor White
        Write-Host $div -ForegroundColor DarkGray
    } `
    -FormatItem {
        param($rec, $globalIdx)
        $mark = if ($rec.IsActive) { "●" } else { "○" }
        return @{
            Columns = @(
                @{ Text = "$mark $($rec.Name)"; Width = 40; Color = $(if ($rec.IsActive) { "Green" } else { "White" }) }
                @{ Text = $rec.StateText;       Width = 14; Color = $rec.Color }
                @{ Text = $rec.SizeText;        Width = 10; Color = "Gray" }
                @{ Text = $rec.Desc;            Width = 0;  Color = "DarkGray" }
            )
            Desc = $rec.Desc
        }
    }
