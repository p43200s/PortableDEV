# ==============================================================================
# 終端機 UI 引擎
# ==============================================================================

$script:Esc = [char]27
$script:AnsiMap = @{}
foreach ($pair in ('Reset=0m ClearEol=K ClearDown=J Black=30m DarkRed=31m DarkGreen=32m DarkYellow=33m ' +
        'DarkBlue=34m DarkMagenta=35m DarkCyan=36m Gray=37m DarkGray=90m Red=91m Green=92m Yellow=93m ' +
        'Blue=94m Magenta=95m Cyan=96m White=97m BgGreen=42m BgCyan=46m BgDarkGray=100m').Split(' ')) {
    $k, $v = $pair.Split('=')
    $script:AnsiMap[$k] = "$($script:Esc)[$v"
}
Remove-Variable pair, k, v

function ConvertTo-AnsiText {
    param([string]$Text, [string]$Fg = "White", [string]$Bg = "")
    if ([string]::IsNullOrEmpty($Text)) { return "" }
    $fgCode = if ($script:AnsiMap.ContainsKey($Fg)) { $script:AnsiMap[$Fg] } else { $script:AnsiMap.White }
    $bgCode = if ($Bg -and $script:AnsiMap.ContainsKey("Bg$Bg")) { $script:AnsiMap["Bg$Bg"] } else { "" }
    return "$bgCode$fgCode$Text$($script:AnsiMap.Reset)"
}

# 焦點列：前綴箭頭 + 反白內容
function Format-FocusedRow {
    param([string]$Text, [string]$Color = "Cyan", [string]$Prefix = "  ▶ ")
    return (ConvertTo-AnsiText $Prefix $Color) + (ConvertTo-AnsiText $Text "Black" $Color)
}

# ==============================================================================
# 寬度計算（全形中文、CJK 標點、假名、諺文與 Emoji 對齊）
# ==============================================================================

# 雙寬字元區段（起, 迄 成對）：諺文字母 / CJK 部首標點 / 假名注音 / CJK 表意 / 諺文音節 / 相容表意 / 直排小型 / 全形 ASCII / 全形符號
$script:WideRanges = @(0x1100, 0x115F, 0x2E80, 0x303F, 0x3040, 0x312F, 0x3190, 0x9FFF, 0xAC00, 0xD7A3,
                       0xF900, 0xFAFF, 0xFE10, 0xFE6F, 0xFF00, 0xFF60, 0xFFE0, 0xFFE6)

function Get-CharDisplayWidth {
    param([string]$Grapheme)
    if ([string]::IsNullOrEmpty($Grapheme)) { return 0 }
    $code = [int]$Grapheme[0]
    if ($code -lt 0x1100) { return 1 }   # 快速路徑：ASCII 與拉丁字元
    if ($Grapheme.Length -gt 1) {
        try {
            $cp = [char]::ConvertToUtf32($Grapheme, 0)
            if ($cp -ge 0x1F300 -and $cp -le 0x1FAFF) { return 2 }
        } catch {}
    }
    for ($i = 0; $i -lt $script:WideRanges.Count; $i += 2) {
        if ($code -ge $script:WideRanges[$i] -and $code -le $script:WideRanges[$i + 1]) { return 2 }
    }
    return 1
}

function Get-DisplayWidth {
    param([string]$Text)
    $width = 0
    if ([string]::IsNullOrEmpty($Text)) { return $width }
    $enum = [System.Globalization.StringInfo]::GetTextElementEnumerator($Text)
    while ($enum.MoveNext()) { $width += Get-CharDisplayWidth ([string]$enum.Current) }
    return $width
}

function Format-PadRight {
    param([string]$Text, [int]$TotalWidth, [int]$ReserveGap = 1)
    if ($TotalWidth -le 0) { return "" }

    $fullW    = Get-DisplayWidth $Text
    $maxTextW = [Math]::Max(1, $TotalWidth - $ReserveGap)
    if ($fullW -le $maxTextW) { return $Text + (" " * ($TotalWidth - $fullW)) }

    # 超出寬度：逐字元截斷並補上省略號
    $ellipsis = if ($maxTextW -gt 3) { "..." } else { "" }
    $targetW  = [Math]::Max(1, $maxTextW - $ellipsis.Length)
    $curr = 0
    $sb   = [System.Text.StringBuilder]::new($TotalWidth)
    $enum = [System.Globalization.StringInfo]::GetTextElementEnumerator($Text)
    while ($enum.MoveNext()) {
        $el = [string]$enum.Current
        $cw = Get-CharDisplayWidth $el
        if (($curr + $cw) -gt $targetW) { break }
        [void]$sb.Append($el)
        $curr += $cw
    }
    [void]$sb.Append($ellipsis).Append([char]' ', [Math]::Max(0, $TotalWidth - $curr - $ellipsis.Length))
    return $sb.ToString()
}

# 依顯示寬度逐字元折行（全形字元計 2 欄），回傳各行字串；續行前置 $Indent 個空白
function Split-DisplayLines {
    param([string]$Text, [int]$Width, [int]$Indent = 0)
    $out = [System.Collections.Generic.List[string]]::new()
    if ([string]::IsNullOrEmpty($Text)) { return "" }
    $Width = [Math]::Max($Indent + 4, $Width)
    $sb    = [System.Text.StringBuilder]::new()
    $curr  = 0
    $enum  = [System.Globalization.StringInfo]::GetTextElementEnumerator($Text)
    while ($enum.MoveNext()) {
        $el = [string]$enum.Current
        $cw = Get-CharDisplayWidth $el
        if (($curr + $cw) -gt $Width) {
            $out.Add($sb.ToString())
            [void]$sb.Clear().Append([char]' ', $Indent)
            $curr = $Indent
            if ($el -eq " ") { continue }   # 續行開頭不留多餘空白
        }
        [void]$sb.Append($el)
        $curr += $cw
    }
    $out.Add($sb.ToString())
    return $out.ToArray()
}

function Get-UiContentWidth {
    param([int]$MaxWidth = 100)
    $w = 78
    try {
        $winW = $Host.UI.RawUI.WindowSize.Width
        if ($winW -gt 20) { $w = [Math]::Min($winW - 2, $MaxWidth) }
    } catch {}
    return [Math]::Max(40, $w)
}

function Get-LineDivider {
    param([string]$Char = "─", [int]$Width = 0)
    if ($Width -le 0) { $Width = Get-UiContentWidth }
    return $Char * $Width
}

# ==============================================================================
# 狀態輸出、標題橫幅與系統報告元件
# ==============================================================================

$script:StatusTags = @{
    INFO = "[INFO] ", "Cyan";  OK  = "[ OK ] ", "Green"; WARN  = "[WARN] ", "Yellow"
    ERR  = "[ERR ] ", "Red";   SKIP = "[SKIP] ", "DarkGray"; CACHE = "[CACH] ", "Magenta"
}

function Write-Status {
    param(
        [ValidateSet("INFO", "OK", "WARN", "ERR", "SKIP", "CACHE")]
        [string]$Level = "INFO",
        [string]$Message
    )
    $tag, $color = $script:StatusTags[$Level]
    [Console]::WriteLine("  " + (ConvertTo-AnsiText $tag $color) + (ConvertTo-AnsiText $Message "White"))
}

function Show-Header {
    param([string]$Subtitle = "", [string]$RootDir = $env:PORTABLE_DEV_ROOT)
    if ([string]::IsNullOrWhiteSpace($RootDir)) { $RootDir = Split-Path -Parent $PSScriptRoot }

    $appName = "可攜式開發環境啟動器"
    $appVer  = ""
    try {
        if (Get-Command "Get-AppConfig" -ErrorAction SilentlyContinue) {
            $cfg = Get-AppConfig -RootDir $RootDir
            if ($cfg.AppName) { $appName = $cfg.AppName }
            if ($cfg.AppVer)  { $appVer  = " v$($cfg.AppVer)" }
        }
    } catch {}

    $div   = ConvertTo-AnsiText (Get-LineDivider -Char "═") "Cyan"
    $title = "  $appName$appVer"
    if (-not [string]::IsNullOrWhiteSpace($Subtitle)) { $title += "  │  $Subtitle" }
    [Console]::WriteLine("$div`n" + (ConvertTo-AnsiText $title "White") + "`n$div")
}

function Write-StepBanner {
    param([int]$Current, [int]$Total, [string]$Title, [string]$ActionLabel = "正在處理")
    $div = ConvertTo-AnsiText (Get-LineDivider) "DarkCyan"
    $txt = ConvertTo-AnsiText "  [$Current / $Total] $ActionLabel：$Title" "Cyan"
    [Console]::WriteLine("`n$div`n$txt`n$div")
}

function Show-EnvironmentReport {
    param([hashtable]$Report)
    if (-not $Report) { return }

    $div = ConvertTo-AnsiText (Get-LineDivider) "DarkGray"
    $sb  = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine($div)

    if ($Report.Items -and $Report.Items.Count -gt 0) { foreach ($item in $Report.Items) {
        $mark, $markColor, $msgColor = if ($item.Ok) { "[✓] ", "Green", "Gray" } else { "[✗] ", "Red", "Red" }
        [void]$sb.AppendLine("  " + (ConvertTo-AnsiText $mark $markColor) + (ConvertTo-AnsiText (Format-PadRight $item.Key 12) "White") +
                             (ConvertTo-AnsiText " : $($item.Message)" $msgColor))
    } }

    if ($Report.EnvSummary -and $Report.EnvSummary.Count -gt 0) {
        [void]$sb.AppendLine("")
        foreach ($envItem in $Report.EnvSummary) {
            [void]$sb.AppendLine("  " + (ConvertTo-AnsiText "• $(Format-PadRight $envItem.Label 16) : " "DarkCyan") + (ConvertTo-AnsiText $envItem.Value "Gray"))
        }
    }

    [void]$sb.AppendLine($div)
    [Console]::Write($sb.ToString())
}

# ==============================================================================
# 滑鼠輸入（Win32 ReadConsoleInput；僅在等待輸入期間開啟滑鼠模式並暫停 QuickEdit，返回前還原）
# ==============================================================================

$script:MouseReady = $null
$script:MouseSrc = @'
using System;
using System.Runtime.InteropServices;

public static class PortableDevConsoleInput
{
    [StructLayout(LayoutKind.Explicit, CharSet = CharSet.Unicode, Size = 20)]
    private struct INPUT_RECORD
    {
        [FieldOffset(0)] public ushort EventType;
        [FieldOffset(4)] public int KeyDown;
        [FieldOffset(10)] public ushort VirtualKeyCode;
        [FieldOffset(4)] public short MouseX;
        [FieldOffset(6)] public short MouseY;
        [FieldOffset(8)] public uint ButtonState;
        [FieldOffset(16)] public uint EventFlags;
    }

    [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr GetStdHandle(int n);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool GetConsoleMode(IntPtr h, out uint m);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool SetConsoleMode(IntPtr h, uint m);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "PeekConsoleInputW")]
    private static extern bool PeekConsoleInput(IntPtr h, [Out] INPUT_RECORD[] buf, uint len, out uint read);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "ReadConsoleInputW")]
    private static extern bool ReadConsoleInput(IntPtr h, [Out] INPUT_RECORD[] buf, uint len, out uint read);

    public static int X;
    public static int Y;
    private static bool _left;
    private static bool _right;

    public static bool Available()
    {
        uint m;
        return GetConsoleMode(GetStdHandle(-10), out m);
    }

    private static bool IsModifier(ushort vk)
    {
        return vk == 0x10 || vk == 0x11 || vk == 0x12 || vk == 0x14 || vk == 0x5B || vk == 0x5C || vk == 0x90 || vk == 0x91 || vk == 0;
    }

    // 回傳 0 = 有按鍵可由 Console.ReadKey 讀取；1 = 左鍵單擊；2 = 左鍵雙擊；3 = 滾輪上；4 = 滾輪下；5 = 右鍵
    public static int Wait()
    {
        IntPtr h = GetStdHandle(-10);
        uint old;
        if (!GetConsoleMode(h, out old)) { return 0; }
        // ENABLE_MOUSE_INPUT | ENABLE_EXTENDED_FLAGS，並暫停 ENABLE_QUICK_EDIT_MODE
        SetConsoleMode(h, (old | 0x10u | 0x80u) & ~0x40u);
        try
        {
            INPUT_RECORD[] buf = new INPUT_RECORD[1];
            uint n;
            while (true)
            {
                WaitForSingleObject(h, 0xFFFFFFFF);
                if (!PeekConsoleInput(h, buf, 1, out n) || n == 0) { continue; }
                INPUT_RECORD r = buf[0];
                if (r.EventType == 1 && r.KeyDown != 0 && !IsModifier(r.VirtualKeyCode)) { return 0; }
                ReadConsoleInput(h, buf, 1, out n);
                if (r.EventType != 2) { continue; }

                X = r.MouseX;
                Y = r.MouseY;
                bool left  = (r.ButtonState & 1u) != 0;
                bool right = (r.ButtonState & 2u) != 0;
                if (r.EventFlags == 4u) { return ((short)(r.ButtonState >> 16)) > 0 ? 3 : 4; }
                if (r.EventFlags == 2u)
                {
                    _left = left;
                    if (left) { return 2; }
                    continue;
                }
                if (r.EventFlags == 0u)
                {
                    bool wasL = _left, wasR = _right;
                    _left = left;
                    _right = right;
                    if (left && !wasL) { return 1; }
                    if (right && !wasR) { return 5; }
                }
            }
        }
        finally
        {
            SetConsoleMode(h, old);
        }
    }
}
'@

# 滑鼠開關：關閉時選單只讀鍵盤、不暫停 QuickEdit，可直接用滑鼠選取並複製畫面文字（設定存於 data\launcher.json 的 MouseEnabled）
$script:MouseEnabled = $true
function Set-MenuMouseEnabled { param([bool]$Enabled) $script:MouseEnabled = $Enabled }
function Get-MenuMouseEnabled { return [bool]$script:MouseEnabled }

function Initialize-MouseInput {
    if ($null -ne $script:MouseReady) { return $script:MouseReady }
    $script:MouseReady = $false
    try {
        if ([Console]::IsInputRedirected) { return $false }
        if (-not ('PortableDevConsoleInput' -as [type])) {
            Add-Type -TypeDefinition $script:MouseSrc -Language CSharp -ErrorAction Stop
        }
        $script:MouseReady = [bool][PortableDevConsoleInput]::Available()
    } catch {
        $script:MouseReady = $false
    }
    return $script:MouseReady
}

# 讀取一筆輸入：鍵盤回傳 ConsoleKeyInfo；滑鼠回傳 @{ Mouse = $true; Kind = Click|DoubleClick|WheelUp|WheelDown|RightClick; X; Y }
function Read-MenuInput {
    if ($script:MouseEnabled -and (Initialize-MouseInput)) {
        while ($true) {
            $kind = [PortableDevConsoleInput]::Wait()
            if ($kind -eq 0) { break }
            $name = @{ 1 = "Click"; 2 = "DoubleClick"; 3 = "WheelUp"; 4 = "WheelDown"; 5 = "RightClick" }[$kind]
            return @{ Mouse = $true; Kind = $name; X = [PortableDevConsoleInput]::X; Y = [PortableDevConsoleInput]::Y }
        }
    }
    return [Console]::ReadKey($true)
}

function New-SyntheticKey {
    param([ConsoleKey]$Key, [char]$Char = [char]0)
    return [ConsoleKeyInfo]::new($Char, $Key, $false, $false, $false)
}

function Wait-UserPause {
    param([string]$Message = "<< 按任意鍵繼續 >>")
    [Console]::WriteLine("`n  " + (ConvertTo-AnsiText $Message "DarkGray"))
    while ($true) {
        $inp = Read-MenuInput
        # 滾輪不視為「繼續」，避免捲動畫面時意外離開
        if ($inp -is [hashtable] -and $inp.Kind -in "WheelUp", "WheelDown") { continue }
        return
    }
}

# 清除畫面並顯示標題（各功能頁共用的開頭）
function Show-Screen {
    param([string]$Subtitle = "", [string]$RootDir = $env:PORTABLE_DEV_ROOT)
    Clear-Host
    Show-Header -Subtitle $Subtitle -RootDir $RootDir
    [Console]::WriteLine("")
}

# 儀表板資訊列：「  標籤      ：值  附註」
function Write-InfoLine {
    param([string]$Label, [string]$Value, [string]$Color = "White", [string]$Note = "")
    $line = "  " + (ConvertTo-AnsiText "$(Format-PadRight $Label 11 0)：" "DarkCyan") + (ConvertTo-AnsiText $Value $Color)
    if ($Note) { $line += ConvertTo-AnsiText "  $Note" "Gray" }
    [Console]::WriteLine($line)
}

# ==============================================================================
# 互動式游標確認元件
# ==============================================================================

function Confirm-CursorYesNo {
    param([Parameter(Mandatory)][string]$Prompt, [bool]$DefaultYes = $true)
    $selectedYes = $DefaultYes
    $option = { param($label, $on) if ($on) { ConvertTo-AnsiText "[ $label ]" "Black" "Cyan" } else { ConvertTo-AnsiText "  $label  " "DarkGray" } }
    [Console]::CursorVisible = $false
    [Console]::WriteLine("")
    try {
        # 滑鼠點選區域（每個選項顯示寬度 = 標籤寬 + 4）
        $optW   = (Get-DisplayWidth "是 (Y)") + 4
        $winW   = 80
        try { $winW = [Console]::WindowWidth } catch {}
        # 提示文字過長時，提示獨立成行（由終端機自然折行），選項改到下一行重繪，避免 `r 重繪時折行殘影
        $split  = (2 + (Get-DisplayWidth $Prompt) + 2 + $optW * 2 + 1) -ge $winW
        $lead   = "  "
        if ($split) { [Console]::WriteLine("  " + (ConvertTo-AnsiText $Prompt "Yellow")); $lead = "    " }
        $yesX   = if ($split) { 4 } else { 2 + (Get-DisplayWidth $Prompt) + 2 }
        $noX    = $yesX + $optW + 1
        while ($true) {
            $lineY = [Console]::CursorTop
            $promptPart = if ($split) { "" } else { (ConvertTo-AnsiText $Prompt "Yellow") + "  " }
            [Console]::Write("`r$lead" + $promptPart + (& $option "是 (Y)" $selectedYes) + " " +
                             (& $option "否 (N)" (-not $selectedYes)) + $script:AnsiMap.ClearEol)
            $inp = Read-MenuInput
            if ($inp -is [hashtable]) {
                if ($inp.Kind -in "Click", "DoubleClick" -and $inp.Y -eq $lineY) {
                    $hit = if ($inp.X -ge $yesX -and $inp.X -lt $yesX + $optW) { $true }
                           elseif ($inp.X -ge $noX -and $inp.X -lt $noX + $optW) { $false }
                    if ($null -ne $hit) { [Console]::WriteLine(""); return $hit }
                } elseif ($inp.Kind -in "WheelUp", "WheelDown") {
                    $selectedYes = -not $selectedYes
                }
                continue
            }
            $key = $inp.Key
            if ($key -in [ConsoleKey]::LeftArrow, [ConsoleKey]::RightArrow, [ConsoleKey]::UpArrow, [ConsoleKey]::DownArrow, [ConsoleKey]::Tab) {
                $selectedYes = -not $selectedYes
                continue
            }
            $result = switch ($key) {
                ([ConsoleKey]::Y)      { $true }
                ([ConsoleKey]::N)      { $false }
                ([ConsoleKey]::Escape) { $false }
                ([ConsoleKey]::Enter)  { $selectedYes }
            }
            if ($null -ne $result) { [Console]::WriteLine(""); return $result }
        }
    } finally {
        [Console]::CursorVisible = $true
    }
}

# ==============================================================================
# 統一互動式游標選單引擎（座標定位局部重繪，零閃爍渲染）
# ------------------------------------------------------------------------------
# 項目格式：
#   @{ Key; Label; Desc; Action }       快捷鍵列
#   @{ Cells = @(@{ Text; Color }); Desc } 表格列（搭配 -Columns @(@{ Title; Width })，Width 0 = 填滿剩餘寬度）
#   @{ Separator = $true }              分隔線（單選模式）
# Action / OnExecute / OnKey 回傳 "EXIT" 即離開選單；其他情況重新載入項目（ItemsProvider）並整頁重繪。
# OnKey 回傳 $null 代表不處理該按鍵，交由預設行為。
# 單選模式下選取沒有 Action 的項目時，選單直接回傳該項目（Select-MenuOption 即以此實作）。
# ==============================================================================

function New-ExitButton {
    param([string]$Label = "返回主選單", [string]$Desc = "返回可攜式開發環境啟動器主選單", [string]$Key = "0")
    return @{ Key = $Key; Label = $Label; Desc = $Desc; Action = { "EXIT" } }
}

function Format-KeyRow {
    param($Entry, [bool]$Focused, [int]$Width)
    $kTag = if ($Entry.Key) { "[$($Entry.Key)]" } else { "   " }
    if ($Focused) { return Format-FocusedRow (Format-PadRight "$kTag $($Entry.Label)" ($Width - 4) 0) }
    return "    " + (ConvertTo-AnsiText "$kTag " "Yellow") + (ConvertTo-AnsiText (Format-PadRight $Entry.Label ($Width - 8) 0) "White")
}

function Format-Cells {
    param([array]$Cells, [array]$Columns, [int]$RestWidth, [bool]$Plain)
    $out = ""
    for ($i = 0; $i -lt $Columns.Count; $i++) {
        $w    = if ([int]$Columns[$i].Width -gt 0) { [int]$Columns[$i].Width } else { $RestWidth }
        $text = Format-PadRight ([string]$Cells[$i].Text) $w ([int]($i -lt $Columns.Count - 1))
        $out += if ($Plain) { $text } else { ConvertTo-AnsiText $text $(if ($Cells[$i].Color) { [string]$Cells[$i].Color } else { "White" }) }
    }
    return $out
}

function Invoke-InteractiveMenu {
    param(
        [string]$Subtitle = "",
        [array]$Items = @(),
        [scriptblock]$ItemsProvider = $null,
        [array]$Buttons = @(),
        [array]$Columns = @(),
        [scriptblock]$Header = $null,
        [string]$Hint = "",
        [switch]$Multi,
        [int]$PageSize = 10,
        [string]$ExecuteLabel = "執行已勾選項目",
        [scriptblock]$OnExecute = $null,
        [scriptblock]$OnKey = $null,
        [switch]$NoEscape,
        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )

    $esc        = $script:Esc
    $eol        = $script:AnsiMap.ClearEol
    $picked     = [System.Collections.Generic.HashSet[int]]::new()   # 已勾選項目的全域索引
    $rowY       = @{}                                                # 邏輯列 → 螢幕行號（局部重繪定位用）
    $cursor     = 0
    $prevCursor = -1
    $pageIdx    = 0
    $reload     = $true
    $fullDraw   = $true
    $lastWin    = -1
    $pageCount  = $null   # 明確初始化：避免巢狀呼叫時讀到外層選單的同名變數
    $btnOffset  = -1      # 重新載入前游標若在執行列 / 按鈕上，記錄其相對位置
    $execRows   = [int][bool]$Multi
    $prefixW    = if ($Multi) { 11 } else { 4 }
    $paged      = $Multi -or $PSBoundParameters.ContainsKey("PageSize")   # 單選模式需明確指定 -PageSize 才分頁
    $fixedW     = 0
    foreach ($c in $Columns) { $fixedW += [int]$c.Width }
    $customHint = [bool]$Hint
    # 操作提示列依滑鼠開關即時產生（任何選單按 [F8] 切換滑鼠模式）；超出寬度時以片段為單位自動換行，不截斷
    $getHintLines = {
        $on    = Get-MenuMouseEnabled
        $parts = [System.Collections.Generic.List[string]]::new()
        if ($customHint) { $parts.Add($Hint.Trim()) }
        else {
            $parts.Add($(if ($Multi) { "操作：[↑/↓] 移動  [Space] 勾選" } else { "操作：[↑/↓] 移動  [Enter] 確認" }))
            if ($on) { $parts.Add($(if ($Multi) { "滑鼠：點選勾選、滾輪移動" } else { "滑鼠：雙擊執行、右鍵返回" })) }
        }
        $parts.Add("[F8] 開／關滑鼠" + $(if ($on) { "" } else { "（目前已關閉，可選取複製文字）" }))

        $out = [System.Collections.Generic.List[string]]::new()
        $cur = ""
        foreach ($p in $parts) {
            $next = if ($cur) { "$cur  $p" } else { "  $p" }
            if ($cur -and (Get-DisplayWidth $next) -gt $width) { $out.Add($cur); $cur = "  $p" } else { $cur = $next }
        }
        if ($cur) { $out.Add($cur) }
        return , $out
    }

    $isSep = { param([int]$r) $r -lt $pageCount -and $Items[$startIdx + $r].Separator }

    $renderRow = {
        param([int]$r, [bool]$on)
        if ($r -ge $pageCount + $execRows) { return Format-KeyRow $Buttons[$r - $pageCount - $execRows] $on $width }
        if ($r -ge $pageCount) {
            $color = if ($picked.Count -gt 0) { "Green" } else { "DarkGray" }
            $label = Format-PadRight "$ExecuteLabel ($($picked.Count) 項)" ($width - 4) 0
            if ($on) { return Format-FocusedRow $label $color }
            return "    " + (ConvertTo-AnsiText $label $color)
        }
        $gIdx = $startIdx + $r
        $item = $Items[$gIdx]
        if ($item.Separator) { return $divider }
        if ($Columns.Count -eq 0) { return Format-KeyRow $item $on $width }

        $box = ""
        $num = ""
        if ($Multi) {
            $chk = $picked.Contains($gIdx)
            $box = if ($chk) { "[✓] " } else { "[ ] " }
            $num = "{0,2}. " -f ($gIdx + 1)
        }
        if ($on) { return Format-FocusedRow ($box + $num + (Format-Cells $item.Cells $Columns $restW $true)) "Cyan" (" " * ($prefixW - $box.Length - $num.Length - 2) + "▶ ") }
        $lead = if ($Multi) { "   " + (ConvertTo-AnsiText $box $(if ($chk) { "Green" } else { "DarkGray" })) + (ConvertTo-AnsiText $num "DarkGray") } else { "    " }
        return $lead + (Format-Cells $item.Cells $Columns $restW $false)
    }

    $describe = {
        param([int]$r)
        if ($r -lt $pageCount) { return $Items[$startIdx + $r].Desc }
        if ($r -lt $pageCount + $execRows) {
            if ($picked.Count -gt 0) { return "按 [Enter] 對已勾選的 $($picked.Count) 個項目執行" }
            return "尚未勾選任何項目（請先在上方清單按 [Space] 勾選）"
        }
        return $Buttons[$r - $pageCount - $execRows].Desc
    }

    # 執行外部回呼（期間顯示游標）；回傳值含 "EXIT" 代表要離開選單
    $invoke = {
        param([scriptblock]$Block, $A1, $A2, $A3)
        [Console]::CursorVisible = $true
        try { $out = & $Block $A1 $A2 $A3 } finally { [Console]::CursorVisible = $false }
        return , @($out | Where-Object { $null -ne $_ })
    }

    [Console]::CursorVisible = $false
    try {
        while ($true) {
            if ($reload) {
                if ($null -ne $pageCount -and $cursor -ge $pageCount) { $btnOffset = $cursor - $pageCount }
                if ($ItemsProvider) { $Items = @(& $ItemsProvider) }
                $picked.Clear()
                $reload   = $false
                $fullDraw = $true
            }

            $pageSz    = if ($paged) { [Math]::Max(1, $PageSize) } else { [Math]::Max(1, $Items.Count) }
            $pages     = [int][Math]::Max(1, [Math]::Ceiling($Items.Count / $pageSz))
            $pageIdx   = [Math]::Min($pageIdx, $pages - 1)
            $startIdx  = $pageIdx * $pageSz
            $pageCount = [Math]::Max(0, [Math]::Min($Items.Count - $startIdx, $pageSz))
            $totalRows = $pageCount + $execRows + $Buttons.Count
            if ($totalRows -eq 0) { return $null }

            # 項目數量變動（如切換篩選）後，游標仍停在原本的執行列 / 按鈕上
            if ($btnOffset -ge 0) { $cursor = $pageCount + $btnOffset; $btnOffset = -1 }
            $cursor = [Math]::Max(0, [Math]::Min($cursor, $totalRows - 1))
            for ($g = 0; $g -lt $totalRows -and (& $isSep $cursor); $g++) { $cursor = ($cursor + 1) % $totalRows }

            $win = $Host.UI.RawUI.WindowSize.Width
            if ($win -ne $lastWin) { $fullDraw = $true; $lastWin = $win }
            $width    = Get-UiContentWidth
            $restW    = [Math]::Max(10, $width - $prefixW - $fixedW)
            $divider  = ConvertTo-AnsiText (Get-LineDivider -Width $width) "DarkGray"
            # 說明列過長時折行（續行對齊「說明：」之後）；整頁重繪時依所有項目中最長的說明固定保留行數，移動焦點時下方提示列不跳動
            $wrapDesc = {
                param([int]$r)
                $d = [string](& $describe $r)
                if (-not $d.Trim()) { return "" }
                return , @(Split-DisplayLines "  說明：$d" ($width - 1) 8)
            }
            if ($fullDraw -or -not $rowY.ContainsKey("Desc")) {
                $descRows = 1
                for ($r = 0; $r -lt $totalRows; $r++) {
                    if (-not (& $isSep $r)) { $descRows = [Math]::Max($descRows, (& $wrapDesc $r).Count) }
                }
                $descRows = [Math]::Min($descRows, 4)
            }
            $descParts = & $wrapDesc $cursor
            $descLines = for ($i = 0; $i -lt $descRows; $i++) {
                $t = if ($i -lt $descParts.Count) { $descParts[$i] } else { "" }
                ConvertTo-AnsiText (Format-PadRight $t $width) "Gray"
            }
            $descLine = @($descLines) -join "$eol$([Environment]::NewLine)"

            if (-not $fullDraw -and $rowY.ContainsKey("Desc")) {
                # 局部重繪：只更新前後焦點列、執行列與說明列
                # $rowY 為緩衝區行號（1 起算），VT 游標定位以可視區為準：conhost 的 ESC[2J 會捲動可視區，需扣除 WindowTop
                $vTop = 0
                try { $vTop = [Console]::WindowTop } catch {}
                $sb = [System.Text.StringBuilder]::new()
                foreach ($r in @($prevCursor, $cursor) + @(if ($Multi) { $pageCount })) {
                    [void]$sb.Append("$esc[$($rowY[$r] - $vTop);1H" + (& $renderRow $r ($r -eq $cursor)) + $eol)
                }
                [void]$sb.Append("$esc[$($rowY.Desc - $vTop);1H$descLine$eol")
                # 游標停回說明列下方的空白行（與整頁重繪後相同），避免選單結束或執行動作時的輸出接在說明列尾端並覆蓋說明列
                [void]$sb.Append("$esc[$($rowY.After - $vTop);1H")
                [Console]::Write($sb.ToString())
            } else {
                [Console]::Write("$esc[H$esc[2J")
                Show-Header -Subtitle $Subtitle -RootDir $RootDir
                if ($Header) { $null = & $Header }
                if ($Columns.Count -gt 0) {
                    $titles = @($Columns | ForEach-Object { @{ Text = $_.Title } })
                    [Console]::WriteLine((" " * $prefixW) + (Format-Cells $titles $Columns $restW $false))
                    [Console]::WriteLine($divider)
                }

                $top   = [Console]::CursorTop
                $lines = [System.Collections.Generic.List[string]]::new()
                $rowY.Clear()
                $addRow = { param([int]$r) $rowY[$r] = $top + $lines.Count + 1; $lines.Add((& $renderRow $r ($r -eq $cursor))) }

                if (-not $Multi) { $lines.Add("") }
                if ($pageCount -eq 0) { $lines.Add((ConvertTo-AnsiText "  （目前沒有符合的項目）" "DarkGray")) }
                for ($r = 0; $r -lt $pageCount; $r++) { & $addRow $r }
                if ($paged) {
                    # 分頁模式固定清單區高度（補空行並保留頁碼列），篩選或翻頁後下方按鈕不會跳動
                    for ($r = [Math]::Max(1, $pageCount); $r -lt $pageSz; $r++) { $lines.Add("") }
                    $pageText = if ($pages -gt 1) { "  第 {0} / {1} 頁（[←/→] 翻頁，或點此列左/右半邊）" -f ($pageIdx + 1), $pages } else { "" }
                    $rowY.Page = $top + $lines.Count + 1
                    $lines.Add((ConvertTo-AnsiText $pageText "DarkGray"))
                }
                if ($totalRows -gt $pageCount) {
                    if (-not $Multi) { $lines.Add("") }
                    $lines.Add($divider)
                }
                for ($r = $pageCount; $r -lt $totalRows; $r++) { & $addRow $r }
                $lines.Add($divider)
                $rowY.Desc = $top + $lines.Count + 1
                foreach ($dl in @($descLines)) { $lines.Add($dl) }
                $hintLines = & $getHintLines
                foreach ($h in $hintLines) { $lines.Add((ConvertTo-AnsiText (Format-PadRight $h $width) "DarkCyan")) }
                $rowY.After = $top + $lines.Count + 1   # 選單下方第一個空白行（游標停駐點）
                [Console]::Write((($lines | ForEach-Object { $_ + $eol }) -join [Environment]::NewLine) + [Environment]::NewLine + $script:AnsiMap.ClearDown)
            }

            $prevCursor  = $cursor
            $fullDraw    = $false
            $keyInfo     = Read-MenuInput

            # [F8] 切換滑鼠模式（全域並寫入設定），整頁重繪以更新說明列
            if ($keyInfo -is [ConsoleKeyInfo] -and $keyInfo.Key -eq [ConsoleKey]::F8) {
                $newState = -not (Get-MenuMouseEnabled)
                Set-MenuMouseEnabled $newState
                if (Get-Command Set-LauncherSetting -ErrorAction SilentlyContinue) {
                    try { Set-LauncherSetting -Name "MouseEnabled" -Value $newState } catch {}
                }
                $fullDraw = $true
                continue
            }

            # 滑鼠事件轉譯：單擊移動焦點、再點焦點列或雙擊 = Enter（多選清單 = 勾選）、滾輪 = 上下、右鍵 = 返回
            if ($keyInfo -is [hashtable]) {
                $m = $keyInfo
                $keyInfo = $null
                switch ($m.Kind) {
                    "WheelUp" {
                        $keyInfo = if ($paged -and $pages -gt 1 -and $cursor -eq 0) { New-SyntheticKey LeftArrow } else { New-SyntheticKey UpArrow }
                    }
                    "WheelDown" {
                        $keyInfo = if ($paged -and $pages -gt 1 -and $cursor -eq $pageCount - 1) { New-SyntheticKey RightArrow } else { New-SyntheticKey DownArrow }
                    }
                    "RightClick" { if (-not $NoEscape) { $keyInfo = New-SyntheticKey Escape ([char]27) } }
                    default {
                        $lineNo = $m.Y + 1
                        $hitRow = $null
                        foreach ($rk in @($rowY.Keys)) { if ($rk -is [int] -and $rowY[$rk] -eq $lineNo) { $hitRow = $rk; break } }
                        if ($null -ne $hitRow -and -not (& $isSep $hitRow)) {
                            $wasFocused = ($hitRow -eq $cursor)
                            $cursor = $hitRow
                            if ($Multi -and $hitRow -lt $pageCount) { $keyInfo = New-SyntheticKey Spacebar ([char]' ') }
                            elseif ($wasFocused -or $m.Kind -eq "DoubleClick") { $keyInfo = New-SyntheticKey Enter ([char]13) }
                        } elseif ($paged -and $pages -gt 1 -and $rowY.ContainsKey("Page") -and $lineNo -eq $rowY.Page) {
                            $keyInfo = if ($m.X -lt ($width / 2)) { New-SyntheticKey LeftArrow } else { New-SyntheticKey RightArrow }
                        }
                    }
                }
                if ($null -eq $keyInfo) { continue }   # 僅移動焦點：下一輪局部重繪
            }
            $focusItem   = if ($cursor -lt $pageCount) { $Items[$startIdx + $cursor] } else { $null }
            $pickedItems = @($picked | Sort-Object | ForEach-Object { $Items[$_] })

            if ($OnKey) {
                $res = & $invoke $OnKey $keyInfo $focusItem $pickedItems
                if ($res -contains "EXIT") { return $null }
                if ($res.Count -gt 0) { $reload = $true; continue }
            }

            $target = $null
            switch ($keyInfo.Key) {
                { $_ -in [ConsoleKey]::UpArrow, [ConsoleKey]::DownArrow } {
                    $dir = if ($_ -eq [ConsoleKey]::UpArrow) { -1 } else { 1 }
                    for ($g = 0; $g -lt $totalRows; $g++) {
                        $cursor = ($cursor + $dir + $totalRows) % $totalRows
                        if (-not (& $isSep $cursor)) { break }
                    }
                }
                { $_ -in [ConsoleKey]::LeftArrow, [ConsoleKey]::RightArrow } {
                    if ($pages -gt 1) {
                        $pageIdx  = ($pageIdx + $(if ($_ -eq [ConsoleKey]::LeftArrow) { -1 } else { 1 }) + $pages) % $pages
                        $cursor   = 0
                        $fullDraw = $true
                    }
                }
                { $_ -in [ConsoleKey]::Spacebar, [ConsoleKey]::Enter } {
                    if ($Multi -and $null -ne $focusItem) {
                        $gIdx = $startIdx + $cursor
                        if (-not $picked.Remove($gIdx)) { [void]$picked.Add($gIdx) }
                    } elseif ($_ -eq [ConsoleKey]::Enter) {
                        if ($null -ne $focusItem) { $target = $focusItem }
                        elseif ($Multi -and $cursor -eq $pageCount) {
                            if ($picked.Count -gt 0 -and $OnExecute) { $target = @{ Action = $OnExecute } }
                        } else { $target = $Buttons[$cursor - $pageCount - $execRows] }
                    }
                }
                ([ConsoleKey]::Escape) {
                    if (-not $NoEscape) { return $null }
                }
                default {
                    $ch = ([string]$keyInfo.KeyChar).ToUpperInvariant()
                    if ($ch.Trim()) {
                        $pool   = @(if (-not $Multi) { $Items }) + $Buttons
                        $target = $pool | Where-Object { $_ -and $_.Key -and ([string]$_.Key).ToUpperInvariant() -eq $ch } | Select-Object -First 1
                    }
                }
            }

            if ($null -ne $target) {
                if (-not $target.Action) { return $target }
                if ((& $invoke $target.Action $pickedItems) -contains "EXIT") { return $null }
                $reload = $true
            }
        }
    } finally {
        # 離開選單時與後續輸出（狀態訊息、下載進度等）間隔一行
        if ($rowY.ContainsKey("Desc")) { [Console]::WriteLine("") }
        [Console]::CursorVisible = $true
    }
}

# 簡易單選對話框：Options 為 @(@{ Key; Label; Desc; Value })，回傳選中的 Value，取消則回傳 $null
function Select-MenuOption {
    param(
        [string]$Subtitle = "",
        [array]$Options = @(),
        [scriptblock]$Header = $null,
        [string]$CancelLabel = "取消",
        [string]$CancelDesc = "不做任何變更",
        [string]$RootDir = $env:PORTABLE_DEV_ROOT
    )
    $choice = Invoke-InteractiveMenu -Subtitle $Subtitle -Items $Options -Header $Header -RootDir $RootDir `
                                     -Buttons @(New-ExitButton -Label $CancelLabel -Desc $CancelDesc)
    if ($null -ne $choice) { return $choice.Value }
    return $null
}

if ($MyInvocation.MyCommand.ScriptBlock.Module) {
    # 匯出清單需放在變數中：dev_build.ps1 封裝時只移除 Export-ModuleMember 這一行
    $exports = @(
        "Get-DisplayWidth", "Format-PadRight", "Split-DisplayLines", "Get-UiContentWidth", "Get-LineDivider",
        "Write-Status", "Show-Header", "Show-Screen", "Write-InfoLine", "Write-StepBanner", "Show-EnvironmentReport", "Wait-UserPause",
        "Confirm-CursorYesNo", "Read-MenuInput", "Set-MenuMouseEnabled", "Get-MenuMouseEnabled", "New-ExitButton", "Invoke-InteractiveMenu", "Select-MenuOption"
    )
    Export-ModuleMember -Function $exports
}
