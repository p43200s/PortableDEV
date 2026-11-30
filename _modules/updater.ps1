$ErrorActionPreference = "Stop"
$RootDir = if ($env:PORTABLE_DEV_ROOT) { $env:PORTABLE_DEV_ROOT } else { Split-Path -Parent $PSScriptRoot }

if (-not (Get-Module -Name "ui"))   { Import-Module (Join-Path $PSScriptRoot "ui.psm1") -Global }
if (-not (Get-Module -Name "core")) { Import-Module (Join-Path $PSScriptRoot "core.psm1") -Global }

Initialize-PortableDirs -RootDir $RootDir

$toolsCfg    = Get-ToolsConfig -RootDir $RootDir
$orderedKeys = @($toolsCfg.Keys | Sort-Object { if ($toolsCfg[$_].Order) { $toolsCfg[$_].Order } else { 999 } })

function Invoke-PortableCleanup {
    $div = Get-LineDivider
    Write-Host ""
    Write-Host $div -ForegroundColor DarkCyan
    Write-Host " 清理暫存與舊版殘留資料夾（自動保留 7zr.exe）" -ForegroundColor Cyan
    Write-Host $div -ForegroundColor DarkCyan

    $cacheDir = Join-Path $RootDir "apps\_cache"
    $cacheSizeMB = 0
    $cleanableCacheItems = @()
    if (Test-Path $cacheDir) {
        $cleanableCacheItems = @(Get-ChildItem -Path $cacheDir -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne "7zr.exe" })
        $cacheFiles = @($cleanableCacheItems | Get-ChildItem -Recurse -File -ErrorAction SilentlyContinue)
        $directFiles = @($cleanableCacheItems | Where-Object { -not $_.PSIsContainer })
        $allFiles = $cacheFiles + $directFiles
        if ($allFiles.Count -gt 0) {
            $cacheSizeMB = [Math]::Round(($allFiles | Measure-Object -Property Length -Sum).Sum / 1MB, 2)
        }
    }
    Write-Status -Level "INFO" -Message "快取目錄 (apps\_cache) 可清理空間約 $cacheSizeMB MB（7zr.exe 將保留）"

    $appsDir = Join-Path $RootDir "apps"
    $validDirs = @("_cache") + ($orderedKeys | ForEach-Object { $toolsCfg[$_].Dir })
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

    Write-Host ""
    $confirm = (Read-Host "確定要清理快取並移除上述舊版資料夾嗎？(Y/N)").Trim()
    if ($confirm -ine "Y") {
        Write-Status -Level "WARN" -Message "已取消清理動作。"
        return
    }

    if ($cleanableCacheItems.Count -gt 0) {
        $cleanableCacheItems | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Write-Status -Level "OK" -Message "已清理 apps\_cache 暫存檔（已保留 7zr.exe）。"
    }

    foreach ($od in $obsoleteDirs) {
        Clear-ToolDirectory -TargetDir $od.FullName
        Write-Status -Level "OK" -Message "已移除舊版資料夾: $($od.Name)"
    }

    Write-Host $div -ForegroundColor DarkCyan
}

function Parse-IdList {
    param(
        [string]$RawText,
        [int]$MaxId
    )
    $ids = @()
    foreach ($token in ($RawText -split '[,\s]+')) {
        if ($token -match '^\d+$') {
            $num = [int]$token
            if ($num -ge 1 -and $num -le $MaxId -and ($ids -notcontains $num)) {
                $ids += $num
            }
        }
    }
    return $ids
}

function Invoke-ToolInstallBatch {
    param([array]$TargetRecords)
    if (-not $TargetRecords -or $TargetRecords.Count -eq 0) { return }

    foreach ($t in $TargetRecords) {
        Write-Host ""
        Write-Status -Level "STEP" -Message "正在處理: $($t.Name)"
        try {
            $meta       = $toolsCfg[$t.Key]
            $scriptName = if ($meta.Installer) { $meta.Installer } else { $t.Key }
            $memFunc    = "Invoke-Installer_$scriptName"
            if (Get-Command $memFunc -ErrorAction SilentlyContinue) {
                & $memFunc -RootDir $RootDir -ToolKey $t.Key -Mode "install"
            } else {
                $installer = Join-Path $PSScriptRoot "installers\$scriptName.ps1"
                if (-not (Test-Path $installer)) {
                    throw "尚未實作安裝模組: $scriptName.ps1"
                }
                & $installer -RootDir $RootDir -ToolKey $t.Key -Mode "install"
            }
        } catch {
            Write-Status -Level "ERR" -Message "$($t.Name) 處理失敗: $($_.Exception.Message)"
        }
    }
    Write-Host ""
    Write-Status -Level "OK" -Message "安裝／更新作業結束！"
    Wait-UserPause
}

function Invoke-ToolToggleBatch {
    param([array]$TargetRecords)
    if (-not $TargetRecords -or $TargetRecords.Count -eq 0) { return }

    Write-Host ""
    foreach ($t in $TargetRecords) {
        if (-not $t.IsInstalled) {
            Write-Status -Level "WARN" -Message "$($t.Name) 尚未安裝，無法切換啟用狀態（請直接輸入編號 $($t.ID) 進行安裝）。"
            continue
        }

        $nextState = -not $t.IsEnabled
        if (-not $nextState) {
            # 準備停用：檢查是否有其他啟用中的工具依賴此工具
            $activeDeps = @(Get-ToolDependents -RootDir $RootDir -TargetToolKey $t.Key -OnlyActive)
            if ($activeDeps.Count -gt 0) {
                $depNames = ($activeDeps | ForEach-Object { $toolsCfg[$_].Name }) -join "、"
                Write-Status -Level "WARN" -Message "注意：$depNames 依賴 $($t.Name)，停用後可能導致相關功能無法啟動。"
            }
            Set-ToolState -RootDir $RootDir -ToolKey $t.Key -Enabled $false
            Write-Status -Level "OK" -Message "已停用: $($t.Name)"
        } else {
            # 準備啟用：若依賴的工具已安裝但被停用，順便自動啟用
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
    $confirm = (Read-Host "確定要徹底移除 [$names] 的程式目錄嗎？(Y/N)").Trim()
    if ($confirm -ine "Y") {
        Write-Status -Level "WARN" -Message "已取消移除動作。"
        Wait-UserPause
        return
    }

    $stateMap = Get-ToolState -RootDir $RootDir
    foreach ($t in $installedTargets) {
        try {
            $meta      = $toolsCfg[$t.Key]
            $targetDir = Join-Path $RootDir "apps\$($meta.Dir)"
            Clear-ToolDirectory -TargetDir $targetDir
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

$filterModes = @("ALL", "INSTALLED", "AGENT", "CORE_RUNTIME")
$filterLabels = @{
    "ALL"          = "全部顯示"
    "INSTALLED"    = "僅已安裝"
    "AGENT"        = "僅 AI Agent"
    "CORE_RUNTIME" = "僅核心/執行環境"
}
$filterIdx = 0

while ($true) {
    Show-Header -Subtitle "工具管理中心" -RootDir $RootDir
    Write-Status -Level "INFO" -Message "正在平行查詢線上最新版本，請稍候..."

    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    try {
        $iss.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass
    } catch {}

    $pool = [RunspaceFactory]::CreateRunspacePool(1, 8, $iss, $Host)
    $pool.Open()
    $jobs = @()

    $isSingleFileMode = [bool]$global:PortableCoreSourceB64

    foreach ($key in $orderedKeys) {
        $meta       = $toolsCfg[$key]
        $scriptName = if ($meta.Installer) { $meta.Installer } else { $key }

        $ps = [PowerShell]::Create()
        $ps.RunspacePool = $pool

        if ($isSingleFileMode) {
            $funcCmd  = Get-Command "Invoke-Installer_$scriptName" -ErrorAction SilentlyContinue
            $funcBody = if ($funcCmd) { $funcCmd.Definition } else { "" }

            [void]$ps.AddScript({
                param($UiB64, $CoreB64, $AppCfg, $FuncBody, $Root, $Key)
                $ErrorActionPreference = "Stop"
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
                if (-not $FuncBody) { return "待實作" }
                try {
                    $global:PortableAppConfig = $AppCfg
                    $uiSrc = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($UiB64))
                    New-Module -Name "PortableUI" -ScriptBlock ([ScriptBlock]::Create($uiSrc)) | Import-Module -Force
                    $coreSrc = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($CoreB64))
                    New-Module -Name "PortableCore" -ScriptBlock ([ScriptBlock]::Create($coreSrc)) | Import-Module -Force
                    $sb = [ScriptBlock]::Create($FuncBody)
                    $info = & $sb -RootDir $Root -ToolKey $Key -Mode "query"
                    if ($info -and $info.Version) { return $info.Version }
                    return "查詢失敗"
                } catch {
                    $msg = $_.Exception.Message
                    if ($msg -match "403|rate limit") { return "API達上限" }
                    return "錯誤: $msg"
                }
            }).AddArgument($global:PortableUISourceB64).AddArgument($global:PortableCoreSourceB64).AddArgument($global:PortableAppConfig).AddArgument($funcBody).AddArgument($RootDir).AddArgument($key)
        } else {
            $installer = Join-Path $PSScriptRoot "installers\$scriptName.ps1"
            [void]$ps.AddScript({
                param($InstallerPath, $Root, $Key)
                $ErrorActionPreference = "Stop"
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
                if (-not (Test-Path $InstallerPath)) { return "待實作" }
                try {
                    $info = & $InstallerPath -RootDir $Root -ToolKey $Key -Mode "query"
                    if ($info -and $info.Version) { return $info.Version }
                    return "查詢失敗"
                } catch {
                    $msg = $_.Exception.Message
                    if ($msg -match "403|rate limit") { return "API達上限" }
                    return "錯誤: $msg"
                }
            }).AddArgument($installer).AddArgument($RootDir).AddArgument($key)
        }

        $jobs += [PSCustomObject]@{ Key = $key; PS = $ps; Handle = $ps.BeginInvoke() }
    }

    $onlineResults = @{}
    foreach ($j in $jobs) {
        $onlineResults[$j.Key] = $j.PS.EndInvoke($j.Handle) | Select-Object -First 1
        $j.PS.Dispose()
    }
    $pool.Close()
    $pool.Dispose()

    $needRequery = $false

    while (-not $needRequery) {
        $stateCache = Get-ToolState -RootDir $RootDir
        $allRecords = @()
        $idx = 1

        foreach ($key in $orderedKeys) {
            $meta        = $toolsCfg[$key]
            $isInstalled = Test-ToolInstalled -RootDir $RootDir -ToolKey $key
            $isEnabled   = if ($isInstalled) { Test-ToolEnabled -RootDir $RootDir -ToolKey $key -StateCache $stateCache } else { $false }

            $verFile   = Join-Path $RootDir "apps\$($meta.Dir)\version.txt"
            $localVer  = if ($isInstalled) {
                if (Test-Path $verFile) { (Get-Content $verFile -First 1).Trim() } else { "已安裝" }
            } else {
                "未安裝"
            }
            $onlineVer = [string]$onlineResults[$key]

            $status     = "已是最新"
            $needUpdate = $false
            $isError    = ($onlineVer -in @("查詢失敗", "API達上限", "待實作")) -or ($onlineVer -like "錯誤:*")

            if (-not $isInstalled) {
                $status = "未安裝"
            } elseif (-not $isError -and $localVer -ne $onlineVer) {
                $status     = "可更新!"
                $needUpdate = $true
            } elseif ($isError) {
                $status = $onlineVer
            }

            $allRecords += [PSCustomObject]@{
                ID          = $idx
                Key         = $key
                Category    = if ($meta.Category) { $meta.Category } else { "Core" }
                Name        = $meta.Name
                IsInstalled = $isInstalled
                IsEnabled   = $isEnabled
                StateLabel  = if (-not $isInstalled) { "  -   " } elseif ($isEnabled) { "[啟用]" } else { "[停用]" }
                LocalVer    = $localVer
                OnlineVer   = if ($onlineVer -like "錯誤:*") { "查詢異常" } else { $onlineVer }
                Status      = $status
                NeedUpdate  = $needUpdate
            }
            $idx++
        }

        $currFilter = $filterModes[$filterIdx]
        $viewRecords = switch ($currFilter) {
            "INSTALLED"    { @($allRecords | Where-Object { $_.IsInstalled }) }
            "AGENT"        { @($allRecords | Where-Object { $_.Category -eq "Agent" }) }
            "CORE_RUNTIME" { @($allRecords | Where-Object { $_.Category -in @("Core", "Runtime") }) }
            default        { $allRecords }
        }

        $installedCount = @($allRecords | Where-Object { $_.IsInstalled }).Count
        $maxId          = $allRecords.Count

        $renderHeaderBlock = {
            $div = Get-LineDivider
            $hId     = Format-PadRight "ID" 4
            $hCat    = Format-PadRight "分類" 7
            $hName   = Format-PadRight "工具名稱" 23
            $hState  = Format-PadRight "啟用狀態" 8
            $hLocal  = Format-PadRight "本地版本" 15
            $hOnline = Format-PadRight "線上最新版本" 15
            Write-Host " 檢視篩選: [$($filterLabels[$currFilter])]   (已安裝: $installedCount / $maxId)" -ForegroundColor DarkCyan
            Write-Host $div -ForegroundColor DarkGray
            Write-Host " $hId │ $hCat │ $hName │ $hState │ $hLocal │ $hOnline │ 更新狀態" -ForegroundColor White
            Write-Host $div -ForegroundColor DarkGray
        }

        $renderItemBlock = {
            param($r)
            $isErrRow = ($r.Status -in @("查詢失敗", "API達上限", "待實作")) -or ($r.Status -like "錯誤:*")
            $rowColor = if ($r.Status -eq "可更新!") {
                "Green"
            } elseif (-not $r.IsInstalled) {
                "Yellow"
            } elseif (-not $r.IsEnabled) {
                "DarkGray"
            } elseif ($isErrRow) {
                "Red"
            } else {
                "Gray"
            }

            $cId     = Format-PadRight ("[{0,2}]" -f $r.ID) 4
            $cCat    = Format-PadRight $r.Category 7 -Truncate
            $cName   = Format-PadRight $r.Name 23 -Truncate
            $cState  = Format-PadRight $r.StateLabel 8
            $cLocal  = Format-PadRight $r.LocalVer 15 -Truncate
            $cOnline = Format-PadRight $r.OnlineVer 15 -Truncate
            Write-Host " $cId │ $cCat │ $cName │ $cState │ $cLocal │ $cOnline │ $($r.Status)" -ForegroundColor $rowColor
        }

        $initHint = if ($installedCount -eq 0) { "   [I] 一鍵建置基礎環境" } else { "" }
        $actionHintText = " [1-$maxId] 安裝/重裝(可逗號多選)   [T 編號] 啟用/停用   [D 編號] 移除`n [A] 更新已安裝項目$initHint   [F] 切換篩選   [C] 清理快取   [R] 重整   [0] 返回"

        $cmd = Invoke-PagedMenu `
            -Title "工具管理中心" `
            -Items $viewRecords `
            -PageSize 7 `
            -RenderHeader $renderHeaderBlock `
            -RenderItem $renderItemBlock `
            -ActionHint $actionHintText `
            -PromptText "請輸入指令" `
            -RootDir $RootDir

        if ($cmd -eq "0") { return }
        if ($cmd -ieq "R") {
            $needRequery = $true
            continue
        }
        if ($cmd -ieq "F") {
            $filterIdx = ($filterIdx + 1) % $filterModes.Count
            continue
        }
        if ($cmd -ieq "C") {
            Invoke-PortableCleanup
            Wait-UserPause
            continue
        }
        if ($cmd -ieq "I" -and $installedCount -eq 0) {
            $baseKeys = @("git", "jdk25", "uv", "nodejs", "vscode")
            $targets  = @($allRecords | Where-Object { $_.Key -in $baseKeys })
            Invoke-ToolInstallBatch -TargetRecords $targets
            continue
        }
        if ($cmd -ieq "A") {
            $targets = @($allRecords | Where-Object { $_.IsInstalled -and $_.NeedUpdate })
            if ($targets.Count -eq 0) {
                Write-Host ""
                Write-Status -Level "OK" -Message "所有已安裝工具皆為最新版本！"
                Wait-UserPause
            } else {
                Invoke-ToolInstallBatch -TargetRecords $targets
            }
            continue
        }
        if ($cmd -match '^(?i)T\s*(.+)$') {
            $ids = Parse-IdList -RawText $Matches[1] -MaxId $maxId
            if ($ids.Count -gt 0) {
                $targets = @($allRecords | Where-Object { $ids -contains $_.ID })
                Invoke-ToolToggleBatch -TargetRecords $targets
            }
            continue
        }
        if ($cmd -match '^(?i)D\s*(.+)$') {
            $ids = Parse-IdList -RawText $Matches[1] -MaxId $maxId
            if ($ids.Count -gt 0) {
                $targets = @($allRecords | Where-Object { $ids -contains $_.ID })
                Invoke-ToolRemoveBatch -TargetRecords $targets
            }
            continue
        }

        # 純數字或逗號分隔數字：安裝／重裝指定工具
        $installIds = Parse-IdList -RawText $cmd -MaxId $maxId
        if ($installIds.Count -gt 0) {
            $targets = @($allRecords | Where-Object { $installIds -contains $_.ID })
            Invoke-ToolInstallBatch -TargetRecords $targets
        }
    }
}