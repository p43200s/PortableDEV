# ==============================================================================
# ui_updater.ps1 - 工具管理中心（秒開列表 + 手動版本檢查快取 + 多選互動引擎）
# ==============================================================================

$ErrorActionPreference = "Stop"
$RootDir = if ($env:PORTABLE_DEV_ROOT) { $env:PORTABLE_DEV_ROOT } else { Split-Path -Parent $PSScriptRoot }

Initialize-PortableDirs -RootDir $RootDir

$toolsCfg    = Get-ToolsConfig -RootDir $RootDir
$orderedKeys = @($toolsCfg.Keys | Sort-Object { if ($toolsCfg[$_].Order) { $toolsCfg[$_].Order } else { 999 } })

# ==============================================================================
# 線上版本快取管理 (data\version_cache.json，30 分鐘內有效)
# ==============================================================================

function Get-VersionCache {
    param([string]$RootDir)
    $cacheFile = Join-Path $RootDir "data\version_cache.json"
    $rawMap    = Read-JsonData -Path $cacheFile
    $result    = @{}
    foreach ($k in $rawMap.Keys) {
        $val = $rawMap[$k]
        if ($val -and $val.Version -and $val.CheckedAt) {
            try {
                $elapsed = ((Get-Date) - [DateTime]::Parse([string]$val.CheckedAt)).TotalMinutes
                if ($elapsed -lt 30) {
                    $result[$k] = [string]$val.Version
                }
            } catch {}
        }
    }
    return $result
}

function Save-VersionCache {
    param(
        [string]$RootDir,
        [hashtable]$VersionMap
    )
    $cacheFile = Join-Path $RootDir "data\version_cache.json"
    $nowStr    = (Get-Date).ToString("o")
    $ordered   = @{}
    foreach ($k in $VersionMap.Keys) {
        $ver = $VersionMap[$k]
        if (-not [string]::IsNullOrWhiteSpace($ver) -and $ver -notin @("查詢失敗", "API達上限", "待實作")) {
            $ordered[$k] = [PSCustomObject]@{
                Version   = $ver
                CheckedAt = $nowStr
            }
        }
    }
    Write-JsonData -Path $cacheFile -Data $ordered -Depth 3
}

function Invoke-QuerySingleToolVersion {
    param([string]$ToolKey)
    try {
        $info = Invoke-ToolInstaller -RootDir $RootDir -ToolKey $ToolKey -Mode "query"
        if ($info -is [string] -and -not [string]::IsNullOrWhiteSpace($info)) {
            return $info.Trim()
        }
        if ($info -and $info.Version) {
            return [string]$info.Version
        }
        return "查詢失敗"
    } catch {
        $msg = $_.Exception.Message
        if ($msg -match "尚未實作安裝模組") { return "待實作" }
        if ($msg -match "403|rate limit")    { return "API達上限" }
        return "查詢失敗"
    }
}

function Invoke-QueryAllToolsVersion {
    param([hashtable]$CacheMap)
    Write-Host ""
    Write-Status -Level "INFO" -Message "正在向官方來源查詢所有工具最新版本..."
    foreach ($key in $orderedKeys) {
        $meta = $toolsCfg[$key]
        Write-Host ("  - 查詢 {0}..." -f $meta.Name) -NoNewline -ForegroundColor DarkGray
        $ver = Invoke-QuerySingleToolVersion -ToolKey $key
        $CacheMap[$key] = $ver
        $color = if ($ver -in @("查詢失敗", "API達上限", "待實作")) { "Red" } else { "Cyan" }
        Write-Host " $ver" -ForegroundColor $color
    }
    Save-VersionCache -RootDir $RootDir -VersionMap $CacheMap
    Write-Status -Level "OK" -Message "版本檢查完成（結果已快取 30 分鐘）。"
    Start-Sleep -Milliseconds 700
}

# ==============================================================================
# 清理快取與舊版殘留目錄
# ==============================================================================

function Invoke-PortableCleanup {
    Clear-Host
    Show-Header -Subtitle "清理暫存與舊版殘留資料夾" -RootDir $RootDir

    $cacheDir = Join-Path $RootDir "apps\_cache"
    $cacheSizeMB = 0
    $cleanableCacheItems = @()
    if (Test-Path $cacheDir) {
        $cleanableCacheItems = @(Get-ChildItem -Path $cacheDir -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne "7zr.exe" })
        $cacheFiles  = @($cleanableCacheItems | Get-ChildItem -Recurse -File -ErrorAction SilentlyContinue)
        $directFiles = @($cleanableCacheItems | Where-Object { -not $_.PSIsContainer })
        $allFiles    = $cacheFiles + $directFiles
        if ($allFiles.Count -gt 0) {
            $cacheSizeMB = [Math]::Round(($allFiles | Measure-Object -Property Length -Sum).Sum / 1MB, 2)
        }
    }
    Write-Host ""
    Write-Status -Level "INFO" -Message "快取目錄 (apps\_cache) 可清理空間約 $cacheSizeMB MB（7zr.exe 將自動保留）"

    $appsDir      = Join-Path $RootDir "apps"
    $validDirs    = @("_cache") + ($orderedKeys | ForEach-Object { $toolsCfg[$_].Dir })
    $obsoleteDirs = @()
    if (Test-Path $appsDir) {
        $obsoleteDirs = @(Get-ChildItem -Path $appsDir -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notin $validDirs })
    }

    if ($obsoleteDirs.Count -gt 0) {
        Write-Status -Level "WARN" -Message "發現已不在目前架構清單中的舊版資料夾（可安全移除）："
        foreach ($od in $obsoleteDirs) {
            Write-Status -Level "WARN" -Message "  - $($od.Name)"
        }
    }

    if ($cacheSizeMB -eq 0 -and $obsoleteDirs.Count -eq 0) {
        Write-Host ""
        Write-Status -Level "OK" -Message "環境非常乾淨，無需清理！"
        return
    }

    if (-not (Confirm-CursorYesNo -Prompt "確定要清理快取並移除上述舊版資料夾嗎？" -DefaultYes $false)) {
        Write-Status -Level "WARN" -Message "已取消清理動作。"
        return
    }

    Write-Host ""
    if ($cleanableCacheItems.Count -gt 0) {
        $cleanableCacheItems | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Write-Status -Level "OK" -Message "已清理 apps\_cache 暫存檔（已保留 7zr.exe）。"
    }

    foreach ($od in $obsoleteDirs) {
        Clear-ToolDirectory -TargetDir $od.FullName
        Write-Status -Level "OK" -Message "已移除舊版資料夾: $($od.Name)"
    }
}

# ==============================================================================
# 批次安裝 / 切換啟用 / 移除邏輯
# ==============================================================================

function Invoke-ToolInstallBatch {
    param(
        [array]$TargetRecords,
        [hashtable]$VersionCache
    )
    if (-not $TargetRecords -or $TargetRecords.Count -eq 0) { return }

    Clear-Host
    Show-Header -Subtitle "安裝／更新可攜式工具" -RootDir $RootDir

    $total = $TargetRecords.Count
    $idx   = 0
    foreach ($t in $TargetRecords) {
        $idx++
        Write-StepBanner -Current $idx -Total $total -Title $t.Name -ActionLabel "正在處理"
        try {
            Invoke-ToolInstaller -RootDir $RootDir -ToolKey $t.Key -Mode "install" | Out-Null

            $installedVer = Get-InstalledToolVersion -RootDir $RootDir -ToolKey $t.Key
            if (-not [string]::IsNullOrWhiteSpace($installedVer)) {
                $VersionCache[$t.Key] = $installedVer
            }
        } catch {
            Write-Status -Level "ERR" -Message "$($t.Name) 處理失敗: $($_.Exception.Message)"
        }
    }
    Save-VersionCache -RootDir $RootDir -VersionMap $VersionCache
    Write-Host ""
    Write-Status -Level "OK" -Message "安裝／更新作業結束！"
    Wait-UserPause
}

function Invoke-ToolToggleBatch {
    param([array]$TargetRecords)
    if (-not $TargetRecords -or $TargetRecords.Count -eq 0) { return }

    Clear-Host
    Show-Header -Subtitle "切換工具啟用狀態" -RootDir $RootDir
    Write-Host ""

    foreach ($t in $TargetRecords) {
        if (-not $t.IsInstalled) {
            Write-Status -Level "WARN" -Message "$($t.Name) 尚未安裝，無法切換啟用狀態（請先勾選並安裝）。"
            continue
        }

        $nextState = -not $t.IsEnabled
        if (-not $nextState) {
            $activeDeps = @(Get-ToolDependents -RootDir $RootDir -TargetToolKey $t.Key -OnlyActive)
            if ($activeDeps.Count -gt 0) {
                $depNames = ($activeDeps | ForEach-Object { $toolsCfg[$_].Name }) -join "、"
                Write-Status -Level "WARN" -Message "注意：$depNames 依賴 $($t.Name)，停用後可能導致相關功能無法啟動。"
            }
            if ($t.Key -eq "llamacpp" -and (Get-Command "Stop-LlamaServerBackground" -ErrorAction SilentlyContinue)) {
                if ((Stop-LlamaServerBackground -RootDir $RootDir -Quiet) -gt 0) {
                    Write-Status -Level "INFO" -Message "已先停止 llama-server 背景服務。"
                }
            }
            Set-ToolState -RootDir $RootDir -ToolKey $t.Key -Enabled $false
            Write-Status -Level "OK" -Message "已停用: $($t.Name)"
        } else {
            $meta = $toolsCfg[$t.Key]
            if ($meta.DependsOn) {
                foreach ($depKey in $meta.DependsOn) {
                    if ((Test-ToolInstalled -RootDir $RootDir -ToolKey $depKey) -and -not (Test-ToolEnabled -RootDir $RootDir -ToolKey $depKey)) {
                        Set-ToolState -RootDir $RootDir -ToolKey $depKey -Enabled $true
                        Write-Status -Level "INFO" -Message "已連動啟用依賴項目: $($toolsCfg[$depKey].Name)"
                    } elseif (-not (Test-ToolInstalled -RootDir $RootDir -ToolKey $depKey)) {
                        Write-Status -Level "WARN" -Message "提醒：$($t.Name) 依賴 $($toolsCfg[$depKey].Name)，請記得一併安裝。"
                    }
                }
            }
            Set-ToolState -RootDir $RootDir -ToolKey $t.Key -Enabled $true
            Write-Status -Level "OK" -Message "已啟用: $($t.Name)"
        }
    }
    Wait-UserPause
}

function Invoke-ToolRemoveBatch {
    param([array]$TargetRecords)
    if (-not $TargetRecords -or $TargetRecords.Count -eq 0) { return }

    Clear-Host
    Show-Header -Subtitle "移除可攜式工具" -RootDir $RootDir

    $installedTargets = @($TargetRecords | Where-Object { $_.IsInstalled })
    if ($installedTargets.Count -eq 0) {
        Write-Host ""
        Write-Status -Level "WARN" -Message "所選項目皆尚未安裝，無需移除。"
        Wait-UserPause
        return
    }

    Write-Host ""
    foreach ($t in $installedTargets) {
        $deps = @(Get-ToolDependents -RootDir $RootDir -TargetToolKey $t.Key)
        $installedDeps = @($deps | Where-Object { Test-ToolInstalled -RootDir $RootDir -ToolKey $_ })
        if ($installedDeps.Count -gt 0) {
            $depNames = ($installedDeps | ForEach-Object { $toolsCfg[$_].Name }) -join "、"
            Write-Status -Level "WARN" -Message "警告：已安裝的 $depNames 依賴 $($t.Name)！"
        }
    }

    $names = ($installedTargets | ForEach-Object { $_.Name }) -join "、"
    if (-not (Confirm-CursorYesNo -Prompt "確定要徹底移除 [$names] 的程式目錄嗎？" -DefaultYes $false)) {
        Write-Status -Level "WARN" -Message "已取消移除動作。"
        Wait-UserPause
        return
    }

    Write-Host ""
    $stateMap = Get-ToolState -RootDir $RootDir
    foreach ($t in $installedTargets) {
        try {
            $meta      = $toolsCfg[$t.Key]
            $targetDir = Join-Path $RootDir "apps\$($meta.Dir)"
            if ($t.Key -eq "llamacpp" -and (Get-Command "Stop-LlamaServerBackground" -ErrorAction SilentlyContinue)) {
                if ((Stop-LlamaServerBackground -RootDir $RootDir -Quiet) -gt 0) {
                    Write-Status -Level "INFO" -Message "已先停止 llama-server 背景服務以解除檔案鎖定。"
                }
            }
            Clear-ToolDirectory -TargetDir $targetDir
            Remove-InstalledToolRecord -RootDir $RootDir -ToolKey $t.Key
            if ($stateMap.ContainsKey($t.Key)) {
                $stateMap.Remove($t.Key)
            }
            Write-Status -Level "OK" -Message "已移除 $($t.Name) (apps\$($meta.Dir))"
        } catch {
            Write-Status -Level "ERR" -Message "$($t.Name) 移除失敗: $($_.Exception.Message)"
        }
    }
    Save-ToolState -RootDir $RootDir -StateMap $stateMap
    Wait-UserPause
}

# ==============================================================================
# 主視圖互動迴圈 (秒開渲染 + 游標多選引擎 + 動態分類篩選)
# ==============================================================================

$onlineCache = Get-VersionCache -RootDir $RootDir
$filterDefs  = @(Get-ToolFilterDefinitions -RootDir $RootDir)
$global:PortableFilterIdx = 0

function Get-ToolRecordsSnapshot {
    param([hashtable]$ActiveFilter)
    $stateCache    = Get-ToolState -RootDir $RootDir
    $manifestCache = Get-InstalledManifest -RootDir $RootDir
    $allRecords    = @()

    foreach ($key in $orderedKeys) {
        $meta        = $toolsCfg[$key]
        $isInstalled = Test-ToolInstalled -RootDir $RootDir -ToolKey $key -ManifestCache $manifestCache
        $isEnabled   = if ($isInstalled) { Test-ToolEnabled -RootDir $RootDir -ToolKey $key -StateCache $stateCache -ManifestCache $manifestCache } else { $false }

        $verStr = if ($isInstalled) { Get-InstalledToolVersion -RootDir $RootDir -ToolKey $key -ManifestCache $manifestCache } else { $null }
        $localVer = if ($isInstalled) {
            if (-not [string]::IsNullOrWhiteSpace($verStr)) { $verStr } else { "已安裝" }
        } else {
            "-"
        }

        $hasCache  = $onlineCache.ContainsKey($key)
        $onlineVer = if ($hasCache) { [string]$onlineCache[$key] } else { "未檢查" }
        $isError   = ($onlineVer -in @("查詢失敗", "API達上限", "待實作"))

        $status      = "未檢查"
        $statusColor = "DarkGray"
        $needUpdate  = $false

        if (-not $isInstalled) {
            $status      = if ($hasCache -and -not $isError) { "可安裝" } elseif ($isError) { $onlineVer } else { "未安裝" }
            $statusColor = if ($isError) { "Red" } else { "Yellow" }
        } elseif (-not $hasCache) {
            $status      = "已安裝 (未檢查)"
            $statusColor = "DarkGray"
        } elseif ($isError) {
            $status      = $onlineVer
            $statusColor = "Red"
        } elseif ($localVer -ne $onlineVer) {
            $status      = "可更新!"
            $statusColor = "Green"
            $needUpdate  = $true
        } else {
            $status      = "已是最新"
            $statusColor = "Green"
        }

        $baseDesc = if (-not [string]::IsNullOrWhiteSpace([string]$meta.Desc)) { [string]$meta.Desc } else { "$($meta.Name) (apps\$($meta.Dir))" }
        $depText  = if ($meta.DependsOn -and $meta.DependsOn.Count -gt 0) { " │ 依賴: $($meta.DependsOn -join ', ')" } else { "" }
        $descStr  = "$baseDesc$depText"

        $allRecords += [PSCustomObject]@{
            Key         = $key
            Category    = if ($meta.Category) { $meta.Category } else { "Core" }
            Name        = $meta.Name
            IsInstalled = $isInstalled
            IsEnabled   = $isEnabled
            StateLabel  = if (-not $isInstalled) { "  -" } elseif ($isEnabled) { "[啟用]" } else { "[停用]" }
            StateColor  = if (-not $isInstalled) { "DarkGray" } elseif ($isEnabled) { "Green" } else { "DarkGray" }
            LocalVer    = $localVer
            LocalColor  = if ($localVer -eq "-") { "DarkGray" } else { "Cyan" }
            OnlineVer   = $onlineVer
            OnlineColor = if (-not $hasCache) { "DarkGray" } elseif ($isError) { "Red" } else { "White" }
            Status      = $status
            StatusColor = $statusColor
            NeedUpdate  = $needUpdate
            Desc        = $descStr
        }
    }

    $viewRecords = @($allRecords | Where-Object { & $ActiveFilter.FilterScript $_ })

    return @{
        All  = $allRecords
        View = $viewRecords
    }
}

while ($true) {
    $currFilterDef  = $filterDefs[$global:PortableFilterIdx]
    $snap           = Get-ToolRecordsSnapshot -ActiveFilter $currFilterDef
    $allRecords     = $snap.All
    $viewList       = $snap.View
    $installedCount = @($allRecords | Where-Object { $_.IsInstalled }).Count
    $div            = Get-LineDivider
    $allFilterNames = (@($filterDefs | ForEach-Object { $_.Label })) -join " / "

    $actionButtons = @(
        @{
            Id     = "CHECK_ALL"
            Key    = "C"
            Label  = "檢查所有工具最新版本"
            Desc   = "向官方 API / GitHub 查詢所有工具的最新版本號（快取 30 分鐘）"
            Action = {
                param($picked)
                Invoke-QueryAllToolsVersion -CacheMap $onlineCache
                return "RETURN_REFRESH"
            }
        }
        @{
            Id     = "UPDATE_ALL"
            Key    = "A"
            Label  = "更新所有已安裝項目"
            Desc   = "自動檢查並升級所有已安裝且有新版本的工具"
            Action = {
                param($picked)
                if ($onlineCache.Count -eq 0) {
                    Invoke-QueryAllToolsVersion -CacheMap $onlineCache
                }
                $latestSnap = Get-ToolRecordsSnapshot -ActiveFilter $filterDefs[0]
                $targets    = @($latestSnap.All | Where-Object { $_.IsInstalled -and $_.NeedUpdate })
                if ($targets.Count -eq 0) {
                    Write-Host ""
                    Write-Status -Level "OK" -Message "所有已安裝工具皆為最新版本！"
                    Wait-UserPause
                } else {
                    Invoke-ToolInstallBatch -TargetRecords $targets -VersionCache $onlineCache
                }
                return "RETURN_REFRESH"
            }
        }
        @{
            Id     = "FILTER"
            Key    = "F"
            Label  = "切換分類篩選 (目前：$($currFilterDef.Label))"
            Desc   = "在「$allFilterNames」之間循環切換"
            Action = {
                param($picked)
                $global:PortableFilterIdx = ($global:PortableFilterIdx + 1) % $filterDefs.Count
                return "RETURN_REFRESH"
            }
        }
        @{
            Id     = "CLEANUP"
            Key    = "X"
            Label  = "清理下載快取與舊版資料夾"
            Desc   = "清除 apps\_cache 暫存檔案（保留 7zr.exe）與已移除工具的殘留目錄"
            Action = {
                param($picked)
                Invoke-PortableCleanup
                Wait-UserPause
                return "RETURN_REFRESH"
            }
        }
        @{
            Id     = "BACK"
            Key    = "0"
            Label  = "返回主選單"
            Desc   = "返回可攜式開發環境啟動器主選單"
            Action = {
                param($picked)
                return "RETURN"
            }
        }
    )

    $customKeyHandler = {
        param($keyInfo, $currGlobalIdx, $pickedArr)
        $vKey = $keyInfo.Key

        if ($vKey -eq [ConsoleKey]::T) {
            $targets = if ($pickedArr -and $pickedArr.Count -gt 0) {
                @($pickedArr | ForEach-Object { $viewList[$_ - 1] })
            } elseif ($currGlobalIdx -ge 0 -and $currGlobalIdx -lt $viewList.Count) {
                @($viewList[$currGlobalIdx])
            } else { @() }

            if ($targets.Count -gt 0) {
                Invoke-ToolToggleBatch -TargetRecords $targets
                return "RETURN_REFRESH"
            }
        }

        if ($vKey -eq [ConsoleKey]::Delete) {
            $targets = if ($pickedArr -and $pickedArr.Count -gt 0) {
                @($pickedArr | ForEach-Object { $viewList[$_ - 1] })
            } elseif ($currGlobalIdx -ge 0 -and $currGlobalIdx -lt $viewList.Count) {
                @($viewList[$currGlobalIdx])
            } else { @() }

            if ($targets.Count -gt 0) {
                Invoke-ToolRemoveBatch -TargetRecords $targets
                return "RETURN_REFRESH"
            }
        }

        return $null
    }

    $navResult = Invoke-MultiSelectMenu `
        -Subtitle "工具管理中心" `
        -Items $viewList `
        -PageSize 10 `
        -RootDir $RootDir `
        -RenderHeaderExtra {
            $hPrefix = "           "
            $hCat    = Format-PadRight "分類" 8
            $hName   = Format-PadRight "工具名稱" 22
            $hState  = Format-PadRight "狀態" 8
            $hLocal  = Format-PadRight "本地版本" 14
            $hOnline = Format-PadRight "線上版本" 14
            $hStat   = "更新狀態"
            Write-Host " 檢視篩選: [$($currFilterDef.Label)]   (已安裝: $installedCount / $($allRecords.Count))   │   熱鍵: [T] 啟用/停用  [Del] 移除" -ForegroundColor DarkCyan
            Write-Host "$hPrefix$hCat$hName$hState$hLocal$hOnline$hStat" -ForegroundColor White
            Write-Host $div -ForegroundColor DarkGray
        } `
        -FormatItem {
            param($rec, $globalIdx)
            return @{
                Cat         = $rec.Category
                Name        = $rec.Name
                State       = $rec.StateLabel
                StateColor  = $rec.StateColor
                LocalVer    = $rec.LocalVer
                LocalColor  = $rec.LocalColor
                OnlineVer   = $rec.OnlineVer
                OnlineColor = $rec.OnlineColor
                Status      = $rec.Status
                StatusColor = $rec.StatusColor
                Desc        = $rec.Desc
            }
        } `
        -ExecutePrefix "安裝／更新已勾選的工具：" `
        -OnExecuteSelected {
            param($pickedIndices)
            $targets = @($pickedIndices | ForEach-Object { $viewList[$_ - 1] })
            Invoke-ToolInstallBatch -TargetRecords $targets -VersionCache $onlineCache
            return "RETURN_REFRESH"
        } `
        -ActionButtons $actionButtons `
        -CustomKeyHandler $customKeyHandler

    if ($null -eq $navResult) { return }
}

