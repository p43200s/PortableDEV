$global:PortableUIWidth = 100

function Set-ConsoleViewport {
    try {
        $rawUI = $Host.UI.RawUI
        $targetWidth = $global:PortableUIWidth + 4
        if ($rawUI.BufferSize.Width -lt $targetWidth) {
            $buf = $rawUI.BufferSize
            $buf.Width = $targetWidth
            $rawUI.BufferSize = $buf
        }
        if ($rawUI.WindowSize.Width -lt $targetWidth -and $targetWidth -le $rawUI.MaxWindowSize.Width) {
            $win = $rawUI.WindowSize
            $win.Width = $targetWidth
            $rawUI.WindowSize = $win
        }
    } catch {}
}

function Get-LineDivider {
    param([string]$Char = "─")
    return ($Char * $global:PortableUIWidth)
}

function Get-VisualWidth {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return 0 }
    $visWidth = 0
    foreach ($char in $Text.ToCharArray()) {
        $code = [int]$char
        # 排除 Box Drawing (0x2500-0x257F) 與單寬符號 (如 › 0x203A)；CJK 與全形符號視為 2 格
        if (($code -ge 0x1100 -and $code -le 0xFFEF -and -not ($code -ge 0x2500 -and $code -le 0x257F)) -or ($code -ge 0x2E80 -and $code -le 0x9FFF)) {
            $visWidth += 2
        } else {
            $visWidth += 1
        }
    }
    return $visWidth
}

function Format-PadRight {
    param(
        [string]$Text,
        [int]$Width,
        [switch]$Truncate
    )
    if ([string]::IsNullOrEmpty($Text)) { return (" " * $Width) }

    $currentText = $Text
    if ($Truncate -and (Get-VisualWidth -Text $currentText) -gt $Width) {
        $acc = ""
        $accW = 0
        $limit = [Math]::Max(0, $Width - 2)
        foreach ($char in $currentText.ToCharArray()) {
            $cw = Get-VisualWidth -Text ([string]$char)
            if (($accW + $cw) -gt $limit) { break }
            $acc += $char
            $accW += $cw
        }
        $currentText = $acc + ".."
    }

    $visWidth = Get-VisualWidth -Text $currentText
    $pad = [Math]::Max(0, $Width - $visWidth)
    return $currentText + (" " * $pad)
}

function Write-Status {
    param(
        [ValidateSet("INFO", "OK", "WARN", "ERR", "STEP", "CACHE", "SKIP", "TIP")]
        [string]$Level = "INFO",
        [string]$Message
    )
    $colorMap = @{
        "INFO"  = "Cyan"
        "OK"    = "Green"
        "WARN"  = "Yellow"
        "ERR"   = "Red"
        "STEP"  = "Magenta"
        "CACHE" = "Green"
        "SKIP"  = "Gray"
        "TIP"   = "Cyan"
    }
    Write-Host "[$Level] " -NoNewline -ForegroundColor $colorMap[$Level]
    Write-Host $Message
}

function Show-Header {
    param(
        [string]$Subtitle = "",
        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )
    Set-ConsoleViewport
    Clear-Host
    $cfg = Get-AppConfig -RootDir $RootDir
    $ver = Get-AppVersion -RootDir $RootDir
    $div = Get-LineDivider

    Write-Host $div -ForegroundColor DarkCyan
    $baseTitle = " $($cfg.AppName) v$ver"
    $title = if ($Subtitle) { "$baseTitle  ›  $Subtitle" } else { $baseTitle }
    Write-Host $title -ForegroundColor Cyan
    Write-Host $div -ForegroundColor DarkCyan
}

function Show-Footer {
    param([string]$HintText = " [ 0] 返回主選單")
    $div = Get-LineDivider
    if ($HintText) {
        Write-Host $div -ForegroundColor DarkCyan
        Write-Host $HintText
    }
    Write-Host $div -ForegroundColor DarkCyan
}

function Wait-UserPause {
    param([string]$Message = "<< 按 Enter 繼續 >>")
    Write-Host ""
    Write-Host $Message -ForegroundColor Yellow
    while ($true) {
        $key = [Console]::ReadKey($true)
        if ($key.Key -eq [ConsoleKey]::Enter) { break }
    }
}

function Invoke-PagedMenu {
    param(
        [string]$Title,
        [array]$Items,
        [int]$PageSize = 7,
        [scriptblock]$RenderHeader,
        [scriptblock]$RenderItem,
        [string]$ActionHint = "",
        [string]$PromptText = "請輸入指令",
        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )

    $totalItems = if ($Items) { $Items.Count } else { 0 }
    $totalPages = [Math]::Max(1, [Math]::Ceiling($totalItems / $PageSize))
    $pageIndex  = 0
    $inputBuf   = ""

    while ($true) {
        $pageSub = if ($totalPages -gt 1) { "$Title  [第 $($pageIndex + 1) / $totalPages 頁]" } else { $Title }
        Show-Header -Subtitle $pageSub -RootDir $RootDir

        if ($RenderHeader) {
            & $RenderHeader
        }

        if ($totalItems -eq 0) {
            Write-Host "  (目前篩選條件下無符合項目)" -ForegroundColor DarkGray
        } else {
            $start = $pageIndex * $PageSize
            $end   = [Math]::Min($start + $PageSize - 1, $totalItems - 1)
            for ($i = $start; $i -le $end; $i++) {
                & $RenderItem $Items[$i]
            }
            # 補齊空白行維持頁面高度穩定，翻頁不閃爍
            $renderedCount = $end - $start + 1
            for ($pad = $renderedCount; $pad -lt $PageSize; $pad++) {
                Write-Host ""
            }
        }

        $navHint = if ($totalPages -gt 1) {
            " [←/PgUp] 上一頁   [→/PgDn] 下一頁   [Esc] 清空/返回"
        } else {
            " [Esc] 清空輸入 / 返回主選單"
        }

        $div = Get-LineDivider
        Write-Host $div -ForegroundColor DarkCyan
        if ($ActionHint) {
            Write-Host $ActionHint
        }
        Write-Host $navHint -ForegroundColor DarkGray
        Write-Host $div -ForegroundColor DarkCyan

        Write-Host "${PromptText}: $inputBuf" -NoNewline

        while ($true) {
            $keyInfo = [Console]::ReadKey($true)
            $key     = $keyInfo.Key
            $ch      = $keyInfo.KeyChar

            if ($key -eq [ConsoleKey]::Enter) {
                Write-Host ""
                return $inputBuf.Trim()
            }
            elseif ($key -in @([ConsoleKey]::LeftArrow, [ConsoleKey]::PageUp)) {
                if ($totalPages -gt 1) {
                    $pageIndex = ($pageIndex - 1 + $totalPages) % $totalPages
                    break
                }
            }
            elseif ($key -in @([ConsoleKey]::RightArrow, [ConsoleKey]::PageDown)) {
                if ($totalPages -gt 1) {
                    $pageIndex = ($pageIndex + 1) % $totalPages
                    break
                }
            }
            elseif ($key -eq [ConsoleKey]::Escape) {
                if ($inputBuf.Length -gt 0) {
                    $inputBuf = ""
                    break
                } else {
                    Write-Host ""
                    return "0"
                }
            }
            elseif ($key -eq [ConsoleKey]::Backspace) {
                if ($inputBuf.Length -gt 0) {
                    $lastChar = $inputBuf.Substring($inputBuf.Length - 1, 1)
                    $charW    = Get-VisualWidth -Text $lastChar
                    $inputBuf = $inputBuf.Substring(0, $inputBuf.Length - 1)
                    Write-Host (("`b" * $charW) + (" " * $charW) + ("`b" * $charW)) -NoNewline
                }
            }
            elseif (-not [char]::IsControl($ch)) {
                $inputBuf += $ch
                Write-Host $ch -NoNewline
            }
        }
    }
}

Export-ModuleMember -Function Set-ConsoleViewport, Get-LineDivider, Get-VisualWidth, Format-PadRight, Write-Status, Show-Header, Show-Footer, Wait-UserPause, Invoke-PagedMenu