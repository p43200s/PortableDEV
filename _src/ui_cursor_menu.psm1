# ==============================================================================
# ui_cursor_menu.psm1 - 無閃爍單選游標選單引擎 (Invoke-CursorMenu)
# ==============================================================================

function Write-CursorMenuRow {
    param(
        [hashtable]$Item,
        [int]$KeyColWidth,
        [int]$Width,
        [bool]$IsSelected,
        [int]$CursorY = -1
    )

    if ($CursorY -ge 0) {
        try { [Console]::SetCursorPosition(0, $CursorY) } catch {}
    }

    $bg      = if ($IsSelected) { @{ BackgroundColor = "DarkCyan" } } else { @{} }
    $pointer = if ($IsSelected) { " ▶ " } else { "   " }
    $keyStr  = if ($Item.Key) { ([string]$Item.Key).ToUpper() } else { "" }
    $keyBox  = if ($keyStr.Length -ge 2) { "[$keyStr]" } else { "[ $keyStr]" }
    $keyText = Format-PadRight -Text $keyBox -Width $KeyColWidth

    $labelText = [string]$Item.Label
    $tagText   = if ($Item.Tag) { [string]$Item.Tag } else { "" }

    $usedW = (Get-VisualWidth -Text $pointer) + $KeyColWidth + 1
    $tagW  = if ($tagText) { (Get-VisualWidth -Text $tagText) + 2 } else { 0 }
    $mainW = [Math]::Max(10, ($Width - 1) - $usedW - $tagW)

    Write-Host $pointer -NoNewline -ForegroundColor $(if ($IsSelected) { "Yellow" } else { "Cyan" }) @bg
    Write-Host "$keyText " -NoNewline -ForegroundColor Yellow @bg
    Write-Host (Format-PadRight -Text $labelText -Width $mainW -Truncate) -NoNewline -ForegroundColor White @bg

    if ($tagText) {
        $tagFg = if ($Item.TagColor) { $Item.TagColor } else { "Green" }
        Write-Host " $tagText " -ForegroundColor $tagFg @bg
    } else {
        Write-Host "" @bg
    }
}

function Invoke-CursorMenu {
    param(
        [string]$Subtitle = "",
        [array]$MenuItems,
        [array]$FooterItems = @(
            @{ Key = "0"; Label = "返回主選單"; Action = { return "RETURN" }; NoPause = $true }
        ),
        [scriptblock]$RenderHeaderExtra = $null,
        [scriptblock]$CustomKeyHandler = $null,
        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )

    $w             = [int]$global:PortableUIWidth
    $selectedIndex = 0
    $digitBuffer   = ""
    $lastDigitTime = [DateTime]::MinValue

    while ($true) {
        Show-Header -Subtitle $Subtitle -RootDir $RootDir
        if ($null -ne $RenderHeaderExtra) { & $RenderHeaderExtra }

        $selectableEntries = [System.Collections.Generic.List[PSCustomObject]]::new()
        $keyColWidth = 4
        foreach ($m in @($MenuItems) + @($FooterItems)) {
            if ($null -ne $m -and -not $m.Separator -and $m.Key) {
                $kStr = ([string]$m.Key).Trim()
                $boxW = if ($kStr.Length -ge 2) { $kStr.Length + 2 } else { 4 }
                if ($boxW -gt $keyColWidth) { $keyColWidth = $boxW }
            }
        }

        foreach ($item in $MenuItems) {
            if ($null -eq $item) { continue }
            if ($item.Separator) { Write-Host ""; continue }
            $rowY = -1; try { $rowY = [Console]::CursorTop } catch {}
            [void]$selectableEntries.Add([PSCustomObject]@{ Item = $item; CursorY = $rowY })
            Write-CursorMenuRow -Item $item -KeyColWidth $keyColWidth -Width $w -IsSelected $false
        }

        if ($null -ne $FooterItems -and $FooterItems.Count -gt 0) {
            Write-Host (Get-LineDivider) -ForegroundColor DarkCyan
            foreach ($fItem in $FooterItems) {
                if ($null -eq $fItem) { continue }
                $fRowY = -1; try { $fRowY = [Console]::CursorTop } catch {}
                [void]$selectableEntries.Add([PSCustomObject]@{ Item = $fItem; CursorY = $fRowY })
                Write-CursorMenuRow -Item $fItem -KeyColWidth $keyColWidth -Width $w -IsSelected $false
            }
        }

        Write-Host (Get-LineDivider) -ForegroundColor DarkCyan
        $descBarY = -1; try { $descBarY = [Console]::CursorTop } catch {}
        Write-Host ""
        Write-Host (Get-LineDivider) -ForegroundColor DarkCyan
        Write-Host " 操作提示：↑↓ 移動游標  │  Enter 確認  │  輸入編號/快捷鍵直達  │  Esc / 0 返回" -ForegroundColor DarkGray
        Write-Host (Get-LineDivider) -ForegroundColor DarkCyan
        $bottomY = -1; try { $bottomY = [Console]::CursorTop } catch {}

        if ($selectableEntries.Count -eq 0) { return }
        if ($selectedIndex -ge $selectableEntries.Count) { $selectedIndex = $selectableEntries.Count - 1 }

        $updateDescBar = {
            param([hashtable]$TargetItem)
            if ($descBarY -ge 0) {
                try { [Console]::SetCursorPosition(0, $descBarY) } catch {}
                $descTxt = if ($TargetItem.Desc) { $TargetItem.Desc } else { $TargetItem.Label }
                Write-Host (Format-PadRight -Text " 說明：$descTxt" -Width $w -Truncate) -NoNewline -ForegroundColor Cyan
            }
        }

        $restoreCursor = {
            if ($bottomY -ge 0) { try { [Console]::SetCursorPosition(0, $bottomY) } catch {} }
            try { [Console]::CursorVisible = $true } catch {}
        }

        $invokeMenuItem = {
            param([hashtable]$TargetItem)
            & $restoreCursor
            if ($TargetItem.Action) {
                try {
                    $res = & $TargetItem.Action
                    if ($res -eq "RETURN") { return "RETURN" }
                    if ($res -eq "EXIT")   { exit 0 }
                    if (-not $TargetItem.NoPause) { Wait-UserPause }
                } catch {
                    Write-Host ""; Write-Status -Level "ERR" -Message $_.Exception.Message; Wait-UserPause
                }
            }
            return "BREAK"
        }

        $initEntry = $selectableEntries[$selectedIndex]
        Write-CursorMenuRow -Item $initEntry.Item -KeyColWidth $keyColWidth -Width $w -IsSelected $true -CursorY $initEntry.CursorY
        & $updateDescBar $initEntry.Item
        $digitBuffer = ""

        try { [Console]::CursorVisible = $false } catch {}
        try {
            while ($true) {
                $keyInfo   = [Console]::ReadKey($true)
                $vKey      = $keyInfo.Key
                $charUpper = ([string]$keyInfo.KeyChar).ToUpper()

                if ($vKey -in @([ConsoleKey]::UpArrow, [ConsoleKey]::DownArrow)) {
                    $digitBuffer = ""
                    $prevIdx = $selectedIndex
                    $delta   = if ($vKey -eq [ConsoleKey]::UpArrow) { -1 } else { 1 }
                    $selectedIndex = ($selectedIndex + $delta + $selectableEntries.Count) % $selectableEntries.Count
                    if ($prevIdx -ne $selectedIndex) {
                        $oldE = $selectableEntries[$prevIdx]
                        $newE = $selectableEntries[$selectedIndex]
                        Write-CursorMenuRow -Item $oldE.Item -KeyColWidth $keyColWidth -Width $w -IsSelected $false -CursorY $oldE.CursorY
                        Write-CursorMenuRow -Item $newE.Item -KeyColWidth $keyColWidth -Width $w -IsSelected $true -CursorY $newE.CursorY
                        & $updateDescBar $newE.Item
                    }
                    continue
                }

                if ($vKey -eq [ConsoleKey]::Escape) { & $restoreCursor; return }

                if ($vKey -eq [ConsoleKey]::Enter) {
                    $actRes = & $invokeMenuItem $selectableEntries[$selectedIndex].Item
                    if ($actRes -eq "RETURN") { return }
                    break
                }

                if ($null -ne $CustomKeyHandler) {
                    & $restoreCursor
                    $customRes = & $CustomKeyHandler $keyInfo
                    if ($customRes -eq "RETURN")  { return }
                    if ($customRes -eq "EXIT")    { exit 0 }
                    if ($customRes -eq "REFRESH") { break }
                    try { [Console]::CursorVisible = $false } catch {}
                }

                if (-not [string]::IsNullOrWhiteSpace($charUpper)) {
                    $now = Get-Date
                    if ($charUpper -match '^\d$') {
                        $digitBuffer = if (($now - $lastDigitTime).TotalMilliseconds -gt 700) { $charUpper } else { $digitBuffer + $charUpper }
                        $lastDigitTime = $now
                    } else {
                        $digitBuffer = $charUpper
                    }

                    $matchedEntry = $selectableEntries | Where-Object { $_.Item.Key -and (([string]$_.Item.Key).ToUpper() -eq $digitBuffer) } | Select-Object -First 1

                    if ($null -eq $matchedEntry -and $digitBuffer.Length -eq 1 -and $digitBuffer -match '^\d$') {
                        $hasMultiPrefix = $selectableEntries | Where-Object { $_.Item.Key -and $_.Item.Key.Length -gt 1 -and $_.Item.Key.StartsWith($digitBuffer) } | Select-Object -First 1
                        if ($null -ne $hasMultiPrefix) {
                            $waitEnd = (Get-Date).AddMilliseconds(450)
                            while ((Get-Date) -lt $waitEnd -and -not [Console]::KeyAvailable) { Start-Sleep -Milliseconds 25 }
                            if ([Console]::KeyAvailable) { continue }
                        }
                    }

                    if ($null -ne $matchedEntry) {
                        $digitBuffer = ""
                        $actRes = & $invokeMenuItem $matchedEntry.Item
                        if ($actRes -eq "RETURN") { return }
                        break
                    }
                }
            }
        }
        finally {
            try { [Console]::CursorVisible = $true } catch {}
        }
    }
}

Export-ModuleMember -Function Invoke-CursorMenu