# ==============================================================================
# ui_tool_manager.ps1 - 工具管理中心（秒開列表 + 手動版本檢查快取 + 多選互動引擎）
# ==============================================================================

$ErrorActionPreference = "Stop"
$RootDir = if ($env:PORTABLE_DEV_ROOT) { $env:PORTABLE_DEV_ROOT } else { Split-Path -Parent $PSScriptRoot }

Initialize-PortableDirs -RootDir $RootDir

$toolsCfg    = Get-ToolsConfig -RootDir $RootDir
$orderedKeys = @($toolsCfg.Keys | Sort-Object { if ($toolsCfg[$_].Order) { $toolsCfg[$_].Order } else { 999 } })
$failMarks   = @("查詢失敗", "API達上限", "待實作")
$cacheFile   = Join-Path $RootDir "data\version_cache.json"

# ==============================================================================
# 線上版本快取 (data\version_cache.json，30 分鐘內有效)
# ==============================================================================

function Get-VersionCache {
    $raw    = Read-JsonData -Path $cacheFile
    $result = @{}
    foreach ($k in $raw.Keys) {
        $val = $raw[$k]
        if (-not ($val -and $val.Version -and $val.CheckedAt)) { continue }
        try {
            if (((Get-Date) - [DateTime]::Parse([string]$val.CheckedAt)).TotalMinutes -lt 30) { $result[$k] = [string]$val.Version }
        } catch {}
    }
    return $result
}

function Save-VersionCache {
    param([hashtable]$VersionMap)
    $now  = (Get-Date).ToString("o")
    $data = @{}
    foreach ($k in $VersionMap.Keys) {
        $ver = $VersionMap[$k]
        if (-not [string]::IsNullOrWhiteSpace($ver) -and $ver -notin $failMarks) {
            $data[$k] = [PSCustomObject]@{ Version = $ver; CheckedAt = $now }
        }
    }
    Write-JsonData -Path $cacheFile -Data $data -Depth 3
}

function Get-OnlineToolVersion {
    param([string]$ToolKey)
    try {
        $info = Invoke-ToolInstaller -RootDir $RootDir -ToolKey $ToolKey -Mode "query"
        if ($info -is [string] -and $info.Trim()) { return $info.Trim() }
        if ($info -and $info.Version) { return [string]$info.Version }
    } catch {
        if ($_.Exception.Message -match "尚未實作安裝模組") { return "待實作" }
        if ($_.Exception.Message -match "403|rate limit")    { return "API達上限" }
    }
    return "查詢失敗"
}

function Update-AllOnlineVersions {
    Write-Host ""
    Write-Status -Level "INFO" -Message "正在向官方來源查詢所有工具最新版本..."
    foreach ($key in $orderedKeys) {
        Write-Host ("  - 查詢 {0}..." -f $toolsCfg[$key].Name) -NoNewline -ForegroundColor DarkGray
        $ver = Get-OnlineToolVersion -ToolKey $key
        $onlineCache[$key] = $ver
        Write-Host " $ver" -ForegroundColor $(if ($ver -in $failMarks) { "Red" } else { "Cyan" })
    }
    Save-VersionCache -VersionMap $onlineCache
    Write-Status -Level "OK" -Message "版本檢查完成（結果已快取 30 分鐘）。"
    Start-Sleep -Milliseconds 700
}

# ==============================================================================
# 清理快取與舊版殘留目錄
# ==============================================================================

function Invoke-PortableCleanup {
    Show-Screen -Subtitle "清理暫存與舊版殘留資料夾" -RootDir $RootDir

    $cacheDir   = Join-Path $RootDir "apps\_cache"
    $cacheItems = @(Get-ChildItem -Path $cacheDir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne "7zr.exe" })
    $cacheBytes = ($cacheItems | ForEach-Object { if ($_.PSIsContainer) { Get-ChildItem $_.FullName -Recurse -File -Force -ErrorAction SilentlyContinue } else { $_ } } |
                   Measure-Object -Property Length -Sum).Sum
    $cacheSizeMB = [Math]::Round([double]$cacheBytes / 1MB, 2)
    Write-Status -Level "INFO" -Message "快取目錄 (apps\_cache) 可清理空間約 $cacheSizeMB MB（7zr.exe 將自動保留）"

    $validDirs    = @("_cache") + ($orderedKeys | ForEach-Object { $toolsCfg[$_].Dir })
    $obsoleteDirs = @(Get-ChildItem -Path (Join-Path $RootDir "apps") -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin $validDirs })
    if ($obsoleteDirs.Count -gt 0) {
        Write-Status -Level "WARN" -Message "發現已不在目前架構清單中的舊版資料夾（可安全移除）："
        foreach ($od in $obsoleteDirs) { Write-Status -Level "WARN" -Message "  - $($od.Name)" }
    }

    if ($cacheItems.Count -eq 0 -and $obsoleteDirs.Count -eq 0) {
        Write-Host ""
        Write-Status -Level "OK" -Message "環境非常乾淨，無需清理！"
        return
    }
    if (-not (Confirm-CursorYesNo -Prompt "確定要清理快取並移除上述舊版資料夾嗎？" -DefaultYes $false)) {
        Write-Status -Level "WARN" -Message "已取消清理動作。"
        return
    }

    Write-Host ""
    if ($cacheItems.Count -gt 0) {
        $cacheItems | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Write-Status -Level "OK" -Message "已清理 apps\_cache 暫存檔（已保留 7zr.exe）。"
    }
    foreach ($od in $obsoleteDirs) {
        Clear-ToolDirectory -TargetDir $od.FullName
        Write-Status -Level "OK" -Message "已移除舊版資料夾: $($od.Name)"
    }
}

# ==============================================================================
# 批次安裝 / 切換啟用 / 移除
# ==============================================================================

function Stop-LlamaForTool {
    param([string]$ToolKey, [string]$Reason = "")
    if ($ToolKey -ne "llamacpp" -or -not (Get-Command "Stop-LlamaServerBackground" -ErrorAction SilentlyContinue)) { return }
    if ((Stop-LlamaServerBackground -RootDir $RootDir -Quiet) -gt 0) {
        Write-Status -Level "INFO" -Message "已先停止 llama-server 背景服務$Reason。"
    }
}

function Get-ToolNames {
    param([array]$Keys)
    return (@($Keys | ForEach-Object { $toolsCfg[$_].Name }) -join "、")
}

function Invoke-ToolInstallBatch {
    param([array]$Targets)
    if ($Targets.Count -eq 0) { return }

    Show-Screen -Subtitle "安裝／更新可攜式工具" -RootDir $RootDir
    $idx = 0
    foreach ($t in $Targets) {
        $idx++
        Write-StepBanner -Current $idx -Total $Targets.Count -Title $t.Name
        try {
            Invoke-ToolInstaller -RootDir $RootDir -ToolKey $t.Key -Mode "install" | Out-Null
            $ver = Get-InstalledToolVersion -RootDir $RootDir -ToolKey $t.Key
            if ($ver) { $onlineCache[$t.Key] = $ver }
        } catch {
            Write-Status -Level "ERR" -Message "$($t.Name) 處理失敗: $($_.Exception.Message)"
        }
    }
    Save-VersionCache -VersionMap $onlineCache
    Write-Host ""
    Write-Status -Level "OK" -Message "安裝／更新作業結束！"
    Wait-UserPause
}

function Invoke-ToolToggleBatch {
    param([array]$Targets)
    Show-Screen -Subtitle "切換工具啟用狀態" -RootDir $RootDir

    foreach ($t in $Targets) {
        if (-not $t.IsInstalled) {
            Write-Status -Level "WARN" -Message "$($t.Name) 尚未安裝，無法切換啟用狀態（請先勾選並安裝）。"
            continue
        }

        if ($t.IsEnabled) {
            $activeDeps = @(Get-ToolDependents -RootDir $RootDir -TargetToolKey $t.Key -OnlyActive)
            if ($activeDeps.Count -gt 0) {
                Write-Status -Level "WARN" -Message "注意：$(Get-ToolNames $activeDeps) 依賴 $($t.Name)，停用後可能導致相關功能無法啟動。"
            }
            Stop-LlamaForTool -ToolKey $t.Key
            Set-ToolState -RootDir $RootDir -ToolKey $t.Key -Enabled $false
            Write-Status -Level "OK" -Message "已停用: $($t.Name)"
            continue
        }

        foreach ($depKey in @($toolsCfg[$t.Key].DependsOn)) {
            if (-not $depKey) { continue }
            if (-not (Test-ToolInstalled -RootDir $RootDir -ToolKey $depKey)) {
                Write-Status -Level "WARN" -Message "提醒：$($t.Name) 依賴 $($toolsCfg[$depKey].Name)，請記得一併安裝。"
            } elseif (-not (Test-ToolEnabled -RootDir $RootDir -ToolKey $depKey)) {
                Set-ToolState -RootDir $RootDir -ToolKey $depKey -Enabled $true
                Write-Status -Level "INFO" -Message "已連動啟用依賴項目: $($toolsCfg[$depKey].Name)"
            }
        }
        Set-ToolState -RootDir $RootDir -ToolKey $t.Key -Enabled $true
        Write-Status -Level "OK" -Message "已啟用: $($t.Name)"
    }
    Wait-UserPause
}

function Invoke-ToolRemoveBatch {
    param([array]$Targets)
    Show-Screen -Subtitle "移除可攜式工具" -RootDir $RootDir

    $installed = @($Targets | Where-Object { $_.IsInstalled })
    if ($installed.Count -eq 0) {
        Write-Status -Level "WARN" -Message "所選項目皆尚未安裝，無需移除。"
        Wait-UserPause
        return
    }

    foreach ($t in $installed) {
        $deps = @(Get-ToolDependents -RootDir $RootDir -TargetToolKey $t.Key | Where-Object { Test-ToolInstalled -RootDir $RootDir -ToolKey $_ })
        if ($deps.Count -gt 0) { Write-Status -Level "WARN" -Message "警告：已安裝的 $(Get-ToolNames $deps) 依賴 $($t.Name)！" }
    }

    $names = ($installed | ForEach-Object { $_.Name }) -join "、"
    if (-not (Confirm-CursorYesNo -Prompt "確定要徹底移除 [$names] 的程式目錄嗎？" -DefaultYes $false)) {
        Write-Status -Level "WARN" -Message "已取消移除動作。"
        Wait-UserPause
        return
    }

    Write-Host ""
    $stateMap = Get-ToolState -RootDir $RootDir
    foreach ($t in $installed) {
        try {
            $dir = $toolsCfg[$t.Key].Dir
            Stop-LlamaForTool -ToolKey $t.Key -Reason "以解除檔案鎖定"
            Clear-ToolDirectory -TargetDir (Join-Path $RootDir "apps\$dir")
            Remove-InstalledToolRecord -RootDir $RootDir -ToolKey $t.Key
            $stateMap.Remove($t.Key)
            Write-Status -Level "OK" -Message "已移除 $($t.Name) (apps\$dir)"
        } catch {
            Write-Status -Level "ERR" -Message "$($t.Name) 移除失敗: $($_.Exception.Message)"
        }
    }
    Save-ToolState -RootDir $RootDir -StateMap $stateMap
    Wait-UserPause
}

# ==============================================================================
# 工具清單資料列
# ==============================================================================

function Get-ToolRecords {
    $stateCache    = Get-ToolState -RootDir $RootDir
    $manifestCache = Get-InstalledManifest -RootDir $RootDir

    foreach ($key in $orderedKeys) {
        $meta        = $toolsCfg[$key]
        $isInstalled = Test-ToolInstalled -RootDir $RootDir -ToolKey $key -ManifestCache $manifestCache
        $isEnabled   = $isInstalled -and (Test-ToolEnabled -RootDir $RootDir -ToolKey $key -StateCache $stateCache -ManifestCache $manifestCache)
        $localVer    = "-"
        if ($isInstalled) {
            $localVer = Get-InstalledToolVersion -RootDir $RootDir -ToolKey $key -ManifestCache $manifestCache
            if ([string]::IsNullOrWhiteSpace($localVer)) { $localVer = "已安裝" }
        }

        $hasCache  = $onlineCache.ContainsKey($key)
        $onlineVer = if ($hasCache) { [string]$onlineCache[$key] } else { "未檢查" }
        $isError   = $onlineVer -in $failMarks
        $needUpdate = $isInstalled -and $hasCache -and -not $isError -and $localVer -ne $onlineVer

        $status, $statusColor = if ($isError)          { $onlineVer, "Red" }
                                elseif (-not $isInstalled) { $(if ($hasCache) { "可安裝" } else { "未安裝" }), "Yellow" }
                                elseif (-not $hasCache)    { "未檢查", "DarkGray" }
                                elseif ($needUpdate)       { "可更新", "Green" }
                                else                       { "最新版", "Green" }

        # ● 啟用中 / ○ 未啟用（與本地端 AI 管理一致）；未安裝以暗灰色顯示
        $mark, $nameColor = if ($isEnabled) { "●", "Green" } elseif ($isInstalled) { "○", "White" } else { "○", "DarkGray" }
        $desc = if ($meta.Desc) { [string]$meta.Desc } else { "$($meta.Name) (apps\$($meta.Dir))" }
        if ($meta.DependsOn) { $desc += " │ 依賴: $($meta.DependsOn -join ', ')" }
        $category = if ($meta.Category) { $meta.Category } else { "Core" }

        [PSCustomObject]@{
            Key         = $key
            Name        = $meta.Name
            Category    = $category
            IsInstalled = $isInstalled
            IsEnabled   = $isEnabled
            NeedUpdate  = $needUpdate
            Desc        = $desc
            Cells       = @(
                @{ Text = $category;  Color = "Gray" }
                @{ Text = "$mark $($meta.Name)"; Color = $nameColor }
                @{ Text = $localVer;  Color = $(if ($isInstalled) { "Cyan" } else { "DarkGray" }) }
                @{ Text = $onlineVer; Color = $(if (-not $hasCache) { "DarkGray" } elseif ($isError) { "Red" } else { "White" }) }
                @{ Text = $status;    Color = $statusColor }
            )
        }
    }
}

# ==============================================================================
# 主視圖（游標多選 + 動態分類篩選）
# ==============================================================================

$onlineCache = Get-VersionCache
$filterDefs  = @(Get-ToolFilterDefinitions -RootDir $RootDir)
$view        = @{ FilterIdx = 0 }

# 篩選按鈕標籤即時顯示目前篩選（按鈕每次重繪時都會讀取 Label）
$filterButton = @{
    Key = "F"; Label = "切換分類篩選：[$($filterDefs[0].Label)]"
    Desc = "在「$(@($filterDefs | ForEach-Object { $_.Label }) -join ' / ')」之間循環切換"
    Action = {
        $view.FilterIdx = ($view.FilterIdx + 1) % $filterDefs.Count
        $filterButton.Label = "切換分類篩選：[$($filterDefs[$view.FilterIdx].Label)]"
    }
}

$buttons = @(
    @{
        Key = "C"; Label = "檢查所有工具最新版本"
        Desc = "向官方 API / GitHub 查詢所有工具的最新版本號（快取 30 分鐘）"
        Action = { Update-AllOnlineVersions }
    }
    @{
        Key = "A"; Label = "更新所有已安裝項目"
        Desc = "自動檢查並升級所有已安裝且有新版本的工具"
        Action = {
            if ($onlineCache.Count -eq 0) { Update-AllOnlineVersions }
            $targets = @(Get-ToolRecords | Where-Object { $_.NeedUpdate })
            if ($targets.Count -gt 0) { Invoke-ToolInstallBatch -Targets $targets; return }
            Write-Host ""
            Write-Status -Level "OK" -Message "所有已安裝工具皆為最新版本！"
            Wait-UserPause
        }
    }
    $filterButton
    @{
        Key = "X"; Label = "清理下載快取與舊版資料夾"
        Desc = "清除 apps\_cache 暫存檔案（保留 7zr.exe）與已移除工具的殘留目錄"
        Action = { Invoke-PortableCleanup; Wait-UserPause }
    }
    (New-ExitButton)
)

Invoke-InteractiveMenu -Multi -Subtitle "工具管理中心" -RootDir $RootDir -Buttons $buttons `
    -Columns @(
        @{ Title = "分類"; Width = 10 }, @{ Title = "工具名稱"; Width = 28 },
        @{ Title = "本地版本"; Width = 20 }, @{ Title = "線上版本"; Width = 20 }, @{ Title = "更新狀態"; Width = 0 }
    ) `
    -ItemsProvider {
        $filter = $filterDefs[$view.FilterIdx]
        @(Get-ToolRecords | Where-Object { & $filter.FilterScript $_ })
    } `
    -Hint "  操作：[↑/↓] 移動  [Space] 勾選  [T] 啟用/停用  [Del] 移除" `
    -ExecuteLabel "安裝／更新已勾選的工具：" `
    -OnExecute {
        param($picked)
        Invoke-ToolInstallBatch -Targets $picked
    } `
    -OnKey {
        param($keyInfo, $focused, $picked)
        $targets = if ($picked.Count -gt 0) { $picked } elseif ($focused) { @($focused) } else { @() }
        if ($targets.Count -eq 0) { return $null }
        switch ($keyInfo.Key) {
            ([ConsoleKey]::T)      { Invoke-ToolToggleBatch -Targets $targets; return "DONE" }
            ([ConsoleKey]::Delete) { Invoke-ToolRemoveBatch -Targets $targets; return "DONE" }
        }
        return $null
    }
