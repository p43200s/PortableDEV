# ==============================================================================
# ui_toolkit.psm1 - 可攜式開發環境啟動器統一終端機 UI 互動與排版引擎
# ==============================================================================

# ==============================================================================
# 基礎排版與寬度計算（支援全形中文字元對齊）
# ==============================================================================

function Get-DisplayWidth {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return 0 }
    $width = 0
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if (($code -ge 0x1100 -and $code -le 0x115F) -or
            ($code -ge 0x2E80 -and $code -le 0x9FFF) -or
            ($code -ge 0xAC00 -and $code -le 0xD7A3) -or
            ($code -ge 0xF900 -and $code -le 0xFAFF) -or
            ($code -ge 0xFE10 -and $code -le 0xFE6F) -or
            ($code -ge 0xFF00 -and $code -le 0xFF60) -or
            ($code -ge 0xFFE0 -and $code -le 0xFFE6)) {
            $width += 2
        } else {
            $width += 1
        }
    }
    return $width
}

function Format-PadRight {
    param(
        [string]$Text,
        [int]$TotalWidth,
        [int]$ReserveGap = 1
    )
    if ($null -eq $Text) { $Text = "" }
    $fullW = Get-DisplayWidth $Text
    $maxTextW = [Math]::Max(1, $TotalWidth - $ReserveGap)

    # 若文字加上保留間距仍在欄位寬度內，直接右補空白
    if ($fullW -le $maxTextW) {
        return ($Text + (" " * ($TotalWidth - $fullW)))
    }

    # 文字過長時，預留 3 格給 "..." 並保留欄間空白
    $ellipsis = if ($maxTextW -gt 3) { "..." } else { "" }
    $targetW  = [Math]::Max(1, $maxTextW - $ellipsis.Length)

    $curr = 0
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $Text.ToCharArray()) {
        $cw = Get-DisplayWidth ([string]$ch)
        if (($curr + $cw) -gt $targetW) {
            break
        }
        [void]$sb.Append($ch)
        $curr += $cw
    }

    $result = $sb.ToString() + $ellipsis
    $pad    = [Math]::Max(0, $TotalWidth - ($curr + $ellipsis.Length))
    return ($result + (" " * $pad))
}

function Get-LineDivider {
    param(
        [string]$Char = "─",
        [int]$Width = 78
    )
    try {
        $winW = $Host.UI.RawUI.WindowSize.Width
        if ($winW -gt 20) {
            $Width = [Math]::Min($winW - 2, 100)
        }
    } catch {}
    return ($Char * $Width)
}

# ==============================================================================
# 狀態輸出、標題橫幅與系統報告元件
# ==============================================================================

function Write-Status {
    param(
        [ValidateSet("INFO", "OK", "WARN", "ERR", "SKIP", "CACHE")]
        [string]$Level = "INFO",
        [string]$Message
    )
    $tagMap = @{
        INFO  = @{ Tag = "[INFO] "; Color = "Cyan" }
        OK    = @{ Tag = "[ OK ] "; Color = "Green" }
        WARN  = @{ Tag = "[WARN] "; Color = "Yellow" }
        ERR   = @{ Tag = "[ERR ] "; Color = "Red" }
        SKIP  = @{ Tag = "[SKIP] "; Color = "DarkGray" }
        CACHE = @{ Tag = "[CACH] "; Color = "Magenta" }
    }
    $cfg = $tagMap[$Level]
    Write-Host ("  " + $cfg.Tag) -NoNewline -ForegroundColor $cfg.Color
    Write-Host $Message -ForegroundColor White
}

function Show-Header {
    param(
        [string]$Subtitle = "",
        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )
    if ([string]::IsNullOrWhiteSpace($RootDir)) {
        $RootDir = Split-Path -Parent $PSScriptRoot
    }

    $appName = "可攜式開發環境啟動器"
    $appVer  = ""
    try {
        if (Get-Command "Get-AppConfig" -ErrorAction SilentlyContinue) {
            $cfg = Get-AppConfig -RootDir $RootDir
            if ($cfg.AppName) { $appName = $cfg.AppName }
            if ($cfg.AppVer)  { $appVer  = " v$($cfg.AppVer)" }
        }
    } catch {}

    $div = Get-LineDivider -Char "═"
    Write-Host $div -ForegroundColor Cyan
    $titleLine = "  $appName$appVer"
    if (-not [string]::IsNullOrWhiteSpace($Subtitle)) {
        $titleLine += "  │  $Subtitle"
    }
    Write-Host $titleLine -ForegroundColor White
    Write-Host $div -ForegroundColor Cyan
}

function Write-StepBanner {
    param(
        [int]$Current,
        [int]$Total,
        [string]$Title,
        [string]$ActionLabel = "正在處理"
    )
    $div = Get-LineDivider -Char "─"
    Write-Host ""
    Write-Host $div -ForegroundColor DarkCyan
    Write-Host "  [$Current / $Total] $ActionLabel：$Title" -ForegroundColor Cyan
    Write-Host $div -ForegroundColor DarkCyan
}

function Show-EnvironmentReport {
    param([hashtable]$Report)
    if (-not $Report) { return }

    $div = Get-LineDivider -Char "─"
    Write-Host $div -ForegroundColor DarkGray

    if ($Report.Items -and $Report.Items.Count -gt 0) {
        foreach ($item in $Report.Items) {
            $kText = Format-PadRight $item.Key 12
            if ($item.Ok) {
                Write-Host "  [✓] " -NoNewline -ForegroundColor Green
                Write-Host $kText -NoNewline -ForegroundColor White
                Write-Host " : $($item.Message)" -ForegroundColor Gray
            } else {
                Write-Host "  [✗] " -NoNewline -ForegroundColor Red
                Write-Host $kText -NoNewline -ForegroundColor White
                Write-Host " : $($item.Message)" -ForegroundColor Red
            }
        }
    }

    if ($Report.EnvSummary -and $Report.EnvSummary.Count -gt 0) {
        Write-Host ""
        foreach ($envItem in $Report.EnvSummary) {
            $lText = Format-PadRight $envItem.Label 16
            Write-Host "  • $lText : " -NoNewline -ForegroundColor DarkCyan
            Write-Host $envItem.Value -ForegroundColor Gray
        }
    }

    Write-Host $div -ForegroundColor DarkGray
}

function Wait-UserPause {
    param([string]$Message = "<< 按任意鍵繼續 >>")
    Write-Host ""
    Write-Host "  $Message" -ForegroundColor DarkGray
    try {
        [void][Console]::ReadKey($true)
    } catch {
        Read-Host | Out-Null
    }
}

# ==============================================================================
# 互動式游標確認元件 (Confirm-CursorYesNo)
# ==============================================================================

function Confirm-CursorYesNo {
    param(
        [Parameter(Mandatory)]
        [string]$Prompt,
        [bool]$DefaultYes = $true
    )
    $selectedYes = $DefaultYes
    $origVisible = $true
    try {
        $origVisible = [Console]::CursorVisible
        [Console]::CursorVisible = $false
    } catch {}

    Write-Host ""
    try {
        while ($true) {
            Write-Host "`r  $Prompt  " -NoNewline -ForegroundColor Yellow
            if ($selectedYes) {
                Write-Host "[ 是 (Y) ]" -NoNewline -ForegroundColor Black -BackgroundColor Cyan
                Write-Host "   否 (N)  " -NoNewline -ForegroundColor DarkGray
            } else {
                Write-Host "  是 (Y)  " -NoNewline -ForegroundColor DarkGray
                Write-Host "[ 否 (N) ]" -NoNewline -ForegroundColor Black -BackgroundColor Cyan
            }

            $key = [Console]::ReadKey($true)
            switch ($key.Key) {
                { $_ -in @([ConsoleKey]::LeftArrow, [ConsoleKey]::RightArrow, [ConsoleKey]::UpArrow, [ConsoleKey]::DownArrow, [ConsoleKey]::Tab) } {
                    $selectedYes = -not $selectedYes
                }
                ([ConsoleKey]::Y) {
                    Write-Host ""
                    return $true
                }
                ([ConsoleKey]::N) {
                    Write-Host ""
                    return $false
                }
                ([ConsoleKey]::Escape) {
                    Write-Host ""
                    return $false
                }
                ([ConsoleKey]::Enter) {
                    Write-Host ""
                    return $selectedYes
                }
            }
        }
    } finally {
        try { [Console]::CursorVisible = $origVisible } catch {}
    }
}

# ==============================================================================
# 統一互動式游標選單引擎（支援 Single 單選模式與 Multi 多選分頁模式）
# ==============================================================================

function Invoke-InteractiveMenu {
    param(
        [ValidateSet("Single", "Multi")]
        [string]$SelectionMode = "Single",
        [string]$Subtitle = "",
        [array]$Items = @(),
        [int]$PageSize = 15,
        [string]$RootDir = $env:PORTABLE_DEV_ROOT,
        [scriptblock]$RenderHeaderExtra = $null,
        [scriptblock]$FormatItem = $null,
        [string]$ExecutePrefix = "執行已勾選項目：",
        [scriptblock]$OnExecuteSelected = $null,
        [array]$ActionButtons = @(),
        [scriptblock]$CustomKeyHandler = $null,
        # 選填：每輪重繪前重新取得項目清單（讓 RETURN_REFRESH 後清單能即時反映最新狀態）
        [scriptblock]$ItemsProvider = $null,
        # 選填：覆寫底部操作提示文字
        [string]$HintText = ""
    )

    $isMulti      = ($SelectionMode -eq "Multi")
    $pickedSet    = New-Object 'System.Collections.Generic.HashSet[int]'
    $cursorRow    = 0
    $pageIdx      = 0
    $needFullClr  = $true
    $lastWinWidth = -1
    $prevHasExec  = $false
    $origVisible  = $true
    try {
        $origVisible = [Console]::CursorVisible
        [Console]::CursorVisible = $false
    } catch {}

    try {
        while ($true) {
            if ($null -ne $ItemsProvider) {
                $Items = @(& $ItemsProvider)
            }
            $itemCount  = if ($Items) { $Items.Count } else { 0 }
            $effPageSz  = if ($isMulti) { $PageSize } else { [Math]::Max(1, $itemCount) }
            $totalPages = if ($itemCount -gt 0) { [Math]::Ceiling($itemCount / $effPageSz) } else { 1 }
            if ($pageIdx -ge $totalPages) { $pageIdx = [Math]::Max(0, $totalPages - 1) }

            $startIdx  = $pageIdx * $effPageSz
            $endIdx    = [Math]::Min($itemCount - 1, $startIdx + $effPageSz - 1)
            $pageCount = if ($itemCount -gt 0) { ($endIdx - $startIdx + 1) } else { 0 }

            $hasExecRow = ($isMulti -and $pickedSet.Count -gt 0)
            $btnCount   = if ($ActionButtons) { $ActionButtons.Count } else { 0 }
            $totalRows  = $pageCount + $(if ($hasExecRow) { 1 } else { 0 }) + $btnCount

            if ($totalRows -eq 0) { return $null }

            # 若游標停在分隔線上，自動往下找最近的可選列
            $guard = 0
            while ($guard -lt $totalRows) {
                if ($cursorRow -ge $totalRows) { $cursorRow = 0 }
                if ($cursorRow -lt 0) { $cursorRow = $totalRows - 1 }
                if ($cursorRow -lt $pageCount -and $Items[$startIdx + $cursorRow].Separator) {
                    $cursorRow++
                    $guard++
                } else {
                    break
                }
            }

            $currWinWidth = 80
            try { $currWinWidth = $Host.UI.RawUI.WindowSize.Width } catch {}
            if ($currWinWidth -ne $lastWinWidth -or ($prevHasExec -and -not $hasExecRow)) {
                $needFullClr  = $true
                $lastWinWidth = $currWinWidth
            }
            $prevHasExec = $hasExecRow

            if ($needFullClr) {
                Clear-Host
                $needFullClr = $false
            } else {
                try { [Console]::SetCursorPosition(0, 0) } catch { Clear-Host }
            }

            $padWidth = [Math]::Max(40, $currWinWidth - 1)

            Show-Header -Subtitle $Subtitle -RootDir $RootDir
            if ($null -ne $RenderHeaderExtra) {
                & $RenderHeaderExtra
            }
            if (-not $isMulti) {
                Write-Host (" " * $padWidth)
            }

            $activeDesc        = ""
            $currGlobalItemIdx = -1

            if ($pageCount -eq 0) {
                Write-Host (Format-PadRight "  （目前篩選條件下無符合的項目）" $padWidth) -ForegroundColor DarkGray
            } else {
                for ($p = 0; $p -lt $pageCount; $p++) {
                    $gIdx      = $startIdx + $p
                    $rec       = $Items[$gIdx]
                    $isFocused = ($cursorRow -eq $p)

                    if ($rec.Separator) {
                     Write-Host (Get-LineDivider -Char "─") -ForegroundColor DarkGray
                     continue
                 }

                    if ($isFocused) { $currGlobalItemIdx = $gIdx }

                    if ($isMulti) {
                        $oneBased  = $gIdx + 1
                        $isChecked = $pickedSet.Contains($oneBased)
                        $fmt = if ($null -ne $FormatItem) {
                            & $FormatItem $rec $gIdx
                        } else {
                            @{
                                Cat = ""; Name = [string]$rec; State = ""; StateColor = "White"
                                LocalVer = ""; LocalColor = "White"; OnlineVer = ""; OnlineColor = "White"
                                Status = ""; StatusColor = "White"; Desc = ""
                            }
                        }
                        if ($isFocused -and $fmt.Desc) { $activeDesc = $fmt.Desc }

                        $pointer = if ($isFocused) { "▶ " } else { "  " }
                        $chkBox  = if ($isChecked) { "[✓]" } else { "[ ]" }
                        $numStr  = "{0,2}." -f $oneBased

                        $cCat    = Format-PadRight $fmt.Cat 8
                        $cName   = Format-PadRight $fmt.Name 22
                        $cState  = Format-PadRight $fmt.State 8
                        $cLocal  = Format-PadRight $fmt.LocalVer 14
                        $cOnline = Format-PadRight $fmt.OnlineVer 14
                        $cStatus = Format-PadRight ([string]$fmt.Status) ([Math]::Max(10, $padWidth - 77))

                        if ($isFocused) {
                            Write-Host " $pointer" -NoNewline -ForegroundColor Cyan
                            Write-Host "$chkBox $numStr $cCat$cName$cState$cLocal$cOnline$cStatus" -ForegroundColor Black -BackgroundColor Cyan
                        } else {
                            Write-Host " $pointer" -NoNewline
                            Write-Host "$chkBox " -NoNewline -ForegroundColor $(if ($isChecked) { "Green" } else { "DarkGray" })
                            Write-Host "$numStr " -NoNewline -ForegroundColor DarkGray
                            Write-Host $cCat -NoNewline -ForegroundColor Gray
                            Write-Host $cName -NoNewline -ForegroundColor White
                            Write-Host $cState -NoNewline -ForegroundColor $fmt.StateColor
                            Write-Host $cLocal -NoNewline -ForegroundColor $fmt.LocalColor
                            Write-Host $cOnline -NoNewline -ForegroundColor $fmt.OnlineColor
                            Write-Host $cStatus -ForegroundColor $fmt.StatusColor
                        }
                    } elseif ($null -ne $FormatItem) {
                        # Single 模式 + FormatItem：回傳 @{ Columns = @(@{ Text; Width; Color }, ...); Desc }，Width = 0 代表填滿剩餘寬度
                        $fmt = & $FormatItem $rec $gIdx
                        if ($isFocused -and $fmt.Desc) { $activeDesc = [string]$fmt.Desc }

                        $usedW = 0
                        foreach ($col in $fmt.Columns) { if ([int]$col.Width -gt 0) { $usedW += [int]$col.Width } }
                        $restW = [Math]::Max(10, $padWidth - 4 - $usedW)

                        if ($isFocused) {
                            $plainLine = ""
                            foreach ($col in $fmt.Columns) {
                                $w = if ([int]$col.Width -gt 0) { [int]$col.Width } else { $restW }
                                $plainLine += (Format-PadRight ([string]$col.Text) $w)
                            }
                            Write-Host "  ▶ " -NoNewline -ForegroundColor Cyan
                            Write-Host (Format-PadRight $plainLine ($padWidth - 4)) -ForegroundColor Black -BackgroundColor Cyan
                        } else {
                            Write-Host "    " -NoNewline
                            $lastColIdx = @($fmt.Columns).Count - 1
                            $ci = 0
                            foreach ($col in $fmt.Columns) {
                                $w     = if ([int]$col.Width -gt 0) { [int]$col.Width } else { $restW }
                                $color = if ($col.Color) { [string]$col.Color } else { "White" }
                                $cell  = Format-PadRight ([string]$col.Text) $w
                                if ($ci -eq $lastColIdx) { Write-Host $cell -ForegroundColor $color }
                                else { Write-Host $cell -NoNewline -ForegroundColor $color }
                                $ci++
                            }
                        }
                    } else {
                        if ($isFocused -and $rec.Desc) { $activeDesc = $rec.Desc }
                        $keyLabel  = if ($rec.Key) { "[$($rec.Key)]" } else { "   " }
                        $labelText = Format-PadRight $rec.Label 20
                        $tailPad   = " " * [Math]::Max(0, $padWidth - 30)

                        if ($isFocused) {
                            Write-Host "  ▶ " -NoNewline -ForegroundColor Cyan
                            Write-Host "$keyLabel $labelText" -NoNewline -ForegroundColor Black -BackgroundColor Cyan
                            Write-Host $tailPad
                        } else {
                            Write-Host "    " -NoNewline
                            Write-Host "$keyLabel " -NoNewline -ForegroundColor Yellow
                            Write-Host "$labelText$tailPad" -ForegroundColor White
                        }
                    }
                }
            }

            if ($isMulti -and $totalPages -gt 1) {
                $pageText = "  第 {0} / {1} 頁（[←/→] 翻頁）" -f ($pageIdx + 1), $totalPages
                Write-Host (Format-PadRight $pageText $padWidth) -ForegroundColor DarkGray
            }

            if ($hasExecRow -or $btnCount -gt 0) {
                if (-not $isMulti) { Write-Host (" " * $padWidth) }
                Write-Host (Get-LineDivider -Char "─") -ForegroundColor DarkGray
            }

            $rowOffset = $pageCount

            if ($hasExecRow) {
                $isExecFocused = ($cursorRow -eq $rowOffset)
                $execLabel     = Format-PadRight "$ExecutePrefix ($($pickedSet.Count) 項)" ($padWidth - 5)
                if ($isExecFocused) {
                    $activeDesc = "立即對已勾選的 $($pickedSet.Count) 項工具執行安裝或更新"
                    Write-Host "  ▶ " -NoNewline -ForegroundColor Green
                    Write-Host " $execLabel" -ForegroundColor Black -BackgroundColor Green
                } else {
                    Write-Host "    " -NoNewline
                    Write-Host $execLabel -ForegroundColor Green
                }
                $rowOffset++
            }

            for ($b = 0; $b -lt $btnCount; $b++) {
                $btn          = $ActionButtons[$b]
                $isBtnFocused = ($cursorRow -eq ($rowOffset + $b))
                $kTag         = if ($btn.Key) { "[$($btn.Key)]" } else { "   " }
                if ($isBtnFocused) {
                    $activeDesc = [string]$btn.Desc
                    Write-Host "  ▶ " -NoNewline -ForegroundColor Cyan
                    Write-Host (Format-PadRight "$kTag $($btn.Label)" ($padWidth - 4)) -ForegroundColor Black -BackgroundColor Cyan
                } else {
                    Write-Host "    " -NoNewline
                    Write-Host "$kTag " -NoNewline -ForegroundColor Yellow
                    Write-Host (Format-PadRight $btn.Label ($padWidth - 9)) -ForegroundColor White
                }
            }

            Write-Host (Get-LineDivider -Char "─") -ForegroundColor DarkGray
            $descLine = if (-not [string]::IsNullOrWhiteSpace($activeDesc)) { "  說明：$activeDesc" } else { "" }
            Write-Host (Format-PadRight $descLine $padWidth) -ForegroundColor Gray
            $hintText = if ($isMulti) {
                "  操作：[↑/↓] 移動  [Space] 勾選  [Enter] 確認  [←/→] 翻頁  [Esc] 返回"
            } elseif (-not [string]::IsNullOrWhiteSpace($HintText)) {
                $HintText
            } else {
                "  操作：[↑/↓] 移動游標   [Enter] 確認執行   [快捷鍵] 直接觸發"
            }
            Write-Host (Format-PadRight $hintText $padWidth) -ForegroundColor DarkCyan

            $keyInfo      = [Console]::ReadKey($true)
            $pickedSorted = @($pickedSet | Sort-Object)

            if ($null -ne $CustomKeyHandler) {
                $customRes = & $CustomKeyHandler $keyInfo $currGlobalItemIdx $pickedSorted
                if ($customRes -eq "RETURN_REFRESH") {
                    $pickedSet.Clear()
                    $needFullClr = $true
                    continue
                } elseif ($customRes -eq "RETURN") {
                    return $null
                }
            }

            switch ($keyInfo.Key) {
                ([ConsoleKey]::UpArrow) {
                    do {
                        $cursorRow = ($cursorRow - 1 + $totalRows) % $totalRows
                    } while ($cursorRow -lt $pageCount -and $Items[$startIdx + $cursorRow].Separator)
                }
                ([ConsoleKey]::DownArrow) {
                    do {
                        $cursorRow = ($cursorRow + 1) % $totalRows
                    } while ($cursorRow -lt $pageCount -and $Items[$startIdx + $cursorRow].Separator)
                }
                ([ConsoleKey]::LeftArrow) {
                    if ($isMulti -and $totalPages -gt 1) {
                        $pageIdx = ($pageIdx - 1 + $totalPages) % $totalPages
                        $cursorRow = 0
                        $needFullClr = $true
                    }
                }
                ([ConsoleKey]::RightArrow) {
                    if ($isMulti -and $totalPages -gt 1) {
                        $pageIdx = ($pageIdx + 1) % $totalPages
                        $cursorRow = 0
                        $needFullClr = $true
                    }
                }
                ([ConsoleKey]::Spacebar) {
                    if ($isMulti -and $cursorRow -lt $pageCount) {
                        $oneBased = $startIdx + $cursorRow + 1
                        if ($pickedSet.Contains($oneBased)) { [void]$pickedSet.Remove($oneBased) }
                        else { [void]$pickedSet.Add($oneBased) }
                    }
                }
                ([ConsoleKey]::Escape) {
                    if ($isMulti) { return $null }
                }
                ([ConsoleKey]::Enter) {
                    if ($cursorRow -lt $pageCount) {
                        if ($isMulti) {
                            $oneBased = $startIdx + $cursorRow + 1
                            if ($pickedSet.Contains($oneBased)) { [void]$pickedSet.Remove($oneBased) }
                            else { [void]$pickedSet.Add($oneBased) }
                        } else {
                            $item = $Items[$startIdx + $cursorRow]
                            if ($null -ne $item.Action) {
                                try { [Console]::CursorVisible = $true } catch {}
                                $res = & $item.Action
                                try { [Console]::CursorVisible = $false } catch {}
                                $needFullClr = $true
                                if ($res -eq "EXIT") { return }
                                if (-not $item.NoPause) { Wait-UserPause }
                            }
                        }
                    } elseif ($hasExecRow -and $cursorRow -eq $pageCount) {
                        if ($null -ne $OnExecuteSelected) {
                            try { [Console]::CursorVisible = $true } catch {}
                            $execRes = & $OnExecuteSelected $pickedSorted
                            try { [Console]::CursorVisible = $false } catch {}
                            $pickedSet.Clear()
                            $needFullClr = $true
                            if ($execRes -eq "RETURN") { return $null }
                            if ($execRes -eq "RETURN_REFRESH") { return "REFRESH" }
                        }
                    } else {
                        $btnIdx = $cursorRow - $pageCount - $(if ($hasExecRow) { 1 } else { 0 })
                        if ($btnIdx -ge 0 -and $btnIdx -lt $btnCount) {
                            $btn = $ActionButtons[$btnIdx]
                            if ($null -ne $btn.Action) {
                                try { [Console]::CursorVisible = $true } catch {}
                                $btnRes = if ($isMulti) { & $btn.Action $pickedSorted } else { & $btn.Action }
                                try { [Console]::CursorVisible = $false } catch {}
                                $needFullClr = $true
                                if ($btnRes -in @("EXIT", "RETURN")) { return $null }
                                if ($btnRes -eq "RETURN_REFRESH") { return "REFRESH" }
                                if (-not $isMulti -and -not $btn.NoPause) { Wait-UserPause }
                            }
                        }
                    }
                }
                default {
                    $chStr = ([string]$keyInfo.KeyChar).ToUpperInvariant()
                    if (-not [string]::IsNullOrWhiteSpace($chStr)) {
                        $handled = $false
                        if (-not $isMulti) {
                            for ($p = 0; $p -lt $pageCount; $p++) {
                                $cand = $Items[$startIdx + $p]
                                if (-not $cand.Separator -and $cand.Key -and ($cand.Key.ToUpperInvariant() -eq $chStr) -and $null -ne $cand.Action) {
                                    $cursorRow = $p
                                    try { [Console]::CursorVisible = $true } catch {}
                                    $res = & $cand.Action
                                    try { [Console]::CursorVisible = $false } catch {}
                                    $needFullClr = $true
                                    if ($res -eq "EXIT") { return }
                                    if (-not $cand.NoPause) { Wait-UserPause }
                                    $handled = $true
                                    break
                                }
                            }
                        }
                        if (-not $handled) {
                            foreach ($btn in $ActionButtons) {
                                if ($btn.Key -and ($btn.Key.ToUpperInvariant() -eq $chStr) -and $null -ne $btn.Action) {
                                    try { [Console]::CursorVisible = $true } catch {}
                                    $btnRes = if ($isMulti) { & $btn.Action $pickedSorted } else { & $btn.Action }
                                    try { [Console]::CursorVisible = $false } catch {}
                                    $needFullClr = $true
                                    if ($btnRes -in @("EXIT", "RETURN")) { return $null }
                                    if ($btnRes -eq "RETURN_REFRESH") { return "REFRESH" }
                                    if (-not $isMulti -and -not $btn.NoPause) { Wait-UserPause }
                                    break
                                }
                            }
                        }
                    }
                }
            }
        }
    } finally {
        try { [Console]::CursorVisible = $origVisible } catch {}
    }
}

# 相容轉接包裝（讓 ui_launcher.ps1 與 ui_updater.ps1 無需修改即可呼叫統一引擎）
function Invoke-CursorMenu {
    param(
        [string]$Subtitle = "",
        [array]$MenuItems = @(),
        [array]$FooterItems = @(),
        [scriptblock]$RenderHeaderExtra = $null,
        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )
    Invoke-InteractiveMenu `
        -SelectionMode "Single" `
        -Subtitle $Subtitle `
        -Items $MenuItems `
        -ActionButtons $FooterItems `
        -RenderHeaderExtra $RenderHeaderExtra `
        -RootDir $RootDir
}

function Invoke-MultiSelectMenu {
    param(
        [string]$Subtitle = "",
        [array]$Items = @(),
        [int]$PageSize = 10,
        [string]$RootDir = $env:PORTABLE_DEV_ROOT,
        [scriptblock]$RenderHeaderExtra = $null,
        [scriptblock]$FormatItem = $null,
        [string]$ExecutePrefix = "執行已勾選項目：",
        [scriptblock]$OnExecuteSelected = $null,
        [array]$ActionButtons = @(),
        [scriptblock]$CustomKeyHandler = $null
    )
    return (Invoke-InteractiveMenu `
        -SelectionMode "Multi" `
        -Subtitle $Subtitle `
        -Items $Items `
        -PageSize $PageSize `
        -RootDir $RootDir `
        -RenderHeaderExtra $RenderHeaderExtra `
        -FormatItem $FormatItem `
        -ExecutePrefix $ExecutePrefix `
        -OnExecuteSelected $OnExecuteSelected `
        -ActionButtons $ActionButtons `
        -CustomKeyHandler $CustomKeyHandler)
}

if ($MyInvocation.MyCommand.ScriptBlock.Module) {
    $exports = @(
        "Get-DisplayWidth", "Format-PadRight", "Get-LineDivider",
        "Write-Status", "Show-Header", "Write-StepBanner", "Show-EnvironmentReport", "Wait-UserPause",
        "Confirm-CursorYesNo", "Invoke-InteractiveMenu", "Invoke-CursorMenu", "Invoke-MultiSelectMenu"
    )
    Export-ModuleMember -Function $exports
}

