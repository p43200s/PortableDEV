# ==============================================================================
# ui_core.psm1 - 終端機基礎排版、字寬計算、狀態標籤與游標確認元件
# ==============================================================================

$global:PortableUIWidth = 100

function Set-ConsoleViewport {
    try {
        $rawUI        = $Host.UI.RawUI
        $targetWidth  = $global:PortableUIWidth + 4
        $targetHeight = 34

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
        if ($rawUI.WindowSize.Height -lt $targetHeight -and $targetHeight -le $rawUI.MaxWindowSize.Height) {
            $win = $rawUI.WindowSize
            $win.Height = $targetHeight
            $rawUI.WindowSize = $win
        }
    } catch {}
}

function Get-LineDivider {
    param([string]$Char = "─")
    # 固定 99 欄，防止在 100 欄視窗中觸發自動折行
    return ($Char * ($global:PortableUIWidth - 1))
}

function Get-VisualWidth {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return 0 }
    $visWidth = 0
    foreach ($char in $Text.ToCharArray()) {
        $code = [int]$char
        if (($code -ge 0x1100 -and $code -le 0x115F) -or
            ($code -ge 0x2E80 -and $code -le 0x9FFF) -or
            ($code -ge 0xAC00 -and $code -le 0xD7AF) -or
            ($code -ge 0xF900 -and $code -le 0xFAFF) -or
            ($code -ge 0xFE10 -and $code -le 0xFE19) -or
            ($code -ge 0xFE30 -and $code -le 0xFE6F) -or
            ($code -ge 0xFF00 -and $code -le 0xFF60) -or
            ($code -ge 0xFFE0 -and $code -le 0xFFE6)) {
            $visWidth += 2
        } else {
            $visWidth += 1
        }
    }
    return $visWidth
}

function Limit-StringDisplayWidth {
    param(
        [string]$Text,
        [int]$MaxWidth
    )
    if ([string]::IsNullOrEmpty($Text) -or $MaxWidth -le 0) { return "" }
    if ((Get-VisualWidth -Text $Text) -le $MaxWidth) { return $Text }
    if ($MaxWidth -le 3) { return "." * $MaxWidth }

    $targetW = $MaxWidth - 3
    $accW    = 0
    $sb      = [System.Text.StringBuilder]::new()

    foreach ($char in $Text.ToCharArray()) {
        $charW = Get-VisualWidth -Text ([string]$char)
        if (($accW + $charW) -gt $targetW) { break }
        [void]$sb.Append($char)
        $accW += $charW
    }
    return "$($sb.ToString())..."
}

function Format-PadRight {
    param(
        [string]$Text,
        [int]$Width,
        [switch]$Truncate
    )
    if ([string]::IsNullOrEmpty($Text)) { return (" " * $Width) }
    $processed = if ($Truncate) { Limit-StringDisplayWidth -Text $Text -MaxWidth $Width } else { $Text }
    $visWidth  = Get-VisualWidth -Text $processed
    $pad       = [Math]::Max(0, $Width - $visWidth)
    return $processed + (" " * $pad)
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
        [string]$RightTag = "",
        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )
    Set-ConsoleViewport
    Clear-Host
    $cfg = Get-AppConfig -RootDir $RootDir
    $ver = Get-AppVersion -RootDir $RootDir
    $div = Get-LineDivider
    $w   = [int]$global:PortableUIWidth - 1

    Write-Host $div -ForegroundColor DarkCyan
    $baseTitle = " $($cfg.AppName) v$ver"
    $leftTitle = if ($Subtitle) { "$baseTitle  ›  $Subtitle" } else { $baseTitle }

    if (-not [string]::IsNullOrWhiteSpace($RightTag)) {
        $rightStr = "$RightTag "
        $rightW   = Get-VisualWidth -Text $rightStr
        $leftW    = [Math]::Max(10, $w - $rightW)
        Write-Host -NoNewline (Format-PadRight -Text $leftTitle -Width $leftW -Truncate) -ForegroundColor Cyan
        Write-Host $rightStr -ForegroundColor Yellow
    } else {
        Write-Host $leftTitle -ForegroundColor Cyan
    }
    Write-Host $div -ForegroundColor DarkCyan
}

function Wait-UserPause {
    param([string]$Message = "<< 按 Enter 繼續 >>")
    Write-Host ""
    Write-Host $Message -ForegroundColor Yellow
    while ([Console]::ReadKey($true).Key -ne [ConsoleKey]::Enter) {}
}

function Confirm-CursorYesNo {
    param(
        [string]$Prompt = "確定要執行此操作嗎？",
        [bool]$DefaultYes = $false
    )

    $selectedYes = $DefaultYes
    Write-Host ""
    Write-Host " $Prompt" -ForegroundColor Yellow

    $optY = -1
    try { $optY = [Console]::CursorTop } catch {}
    $optX = 2

    $drawOptions = {
        if ($optY -ge 0) {
            try { [Console]::SetCursorPosition($optX, $optY) } catch {}
        }
        if ($selectedYes) {
            Write-Host " ▶ [ 是 ] " -NoNewline -ForegroundColor White -BackgroundColor DarkCyan
            Write-Host "   " -NoNewline
            Write-Host "   [ 否 ] " -NoNewline -ForegroundColor DarkGray
        } else {
            Write-Host "   [ 是 ] " -NoNewline -ForegroundColor DarkGray
            Write-Host "   " -NoNewline
            Write-Host " ▶ [ 否 ] " -NoNewline -ForegroundColor White -BackgroundColor DarkCyan
        }
    }

    & $drawOptions
    try { [Console]::CursorVisible = $false } catch {}
    try {
        while ($true) {
            $keyInfo = [Console]::ReadKey($true)
            $vKey    = $keyInfo.Key

            if ($vKey -in @([ConsoleKey]::LeftArrow, [ConsoleKey]::RightArrow, [ConsoleKey]::UpArrow, [ConsoleKey]::DownArrow, [ConsoleKey]::Tab)) {
                $selectedYes = -not $selectedYes
                & $drawOptions
            } elseif ($vKey -eq [ConsoleKey]::Y) {
                $selectedYes = $true
                & $drawOptions
                Write-Host ""
                return $true
            } elseif ($vKey -eq [ConsoleKey]::N -or $vKey -eq [ConsoleKey]::Escape) {
                $selectedYes = $false
                & $drawOptions
                Write-Host ""
                return $false
            } elseif ($vKey -eq [ConsoleKey]::Enter) {
                Write-Host ""
                return $selectedYes
            }
        }
    } finally {
        try { [Console]::CursorVisible = $true } catch {}
    }
}

Export-ModuleMember -Function Set-ConsoleViewport, Get-LineDivider, Get-VisualWidth, Limit-StringDisplayWidth, Format-PadRight, Write-Status, Show-Header, Wait-UserPause, Confirm-CursorYesNo