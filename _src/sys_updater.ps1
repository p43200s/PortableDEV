# ==============================================================================
# sys_updater.ps1 - PortableDEV 自動版本更新檢查與下載模組
# ==============================================================================

function Test-UpdateInternetConnection {
    $tcp = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $tcp.BeginConnect("8.8.8.8", 53, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne(800, $false) -and $tcp.Connected) {
            $tcp.EndConnect($iar)
            return $true
        }
    } catch {} finally {
        $tcp.Close()
    }
    return $false
}

function Invoke-SelfUpdateCheck {
    param(
        [string]$RootDir = $env:PORTABLE_DEV_ROOT,
        [switch]$SilentIfLatest
    )

    # 自動檢查模式下，24 小時內已檢查過則直接跳過，避免每次開啟都等待 GitHub API
    $dataDir = Join-Path $RootDir "data"
    $chkFile = if (Test-Path $dataDir) {
        Join-Path $dataDir ".update_check.txt"
    } else {
        Join-Path $env:TEMP "PortableDEV_UpdateCheck.txt"
    }

    if ($SilentIfLatest -and (Test-Path $chkFile)) {
        try {
            $lastChk = [DateTime]::Parse((Get-Content $chkFile -Raw).Trim())
            if (((Get-Date) - $lastChk).TotalHours -lt 24) { return }
        } catch {}
    }

    if (-not (Test-UpdateInternetConnection)) { return }

    # 記錄本次檢查時間戳記
    try { (Get-Date).ToString("o") | Set-Content $chkFile -Encoding ASCII -Force } catch {}

    $currentVer = ((Get-AppVersion -RootDir $RootDir) -replace '^[vV]\s*', '').Trim()
    $repo       = "p43200s/PortableDEV"
    $apiUrl     = "https://api.github.com/repos/$repo/releases/latest"
    $headers    = @{
        "User-Agent" = "PortableDEV-Updater"
        "Accept"     = "application/vnd.github+json"
    }
    if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
        $headers["Authorization"] = "Bearer $($env:GITHUB_TOKEN)"
    }

    try {
        $release = Invoke-RestMethod -Uri $apiUrl -Headers $headers -TimeoutSec 12 -ErrorAction Stop
    } catch {
        if (-not $SilentIfLatest) {
            Write-Status -Level "WARN" -Message "無法取得 PortableDEV 最新版本資訊：$($_.Exception.Message)"
            Wait-UserPause -Message "<< 按 Enter 進入主選單 >>"
        }
        return
    }

    $latestTag = (($release.tag_name) -replace '^[vV]\s*', '').Trim()
    if ([string]::IsNullOrWhiteSpace($latestTag) -or [string]::IsNullOrWhiteSpace($currentVer)) {
        return
    }

    $isNewer = $false
    try {
        $curBase = ($currentVer -split '-')[0]
        $latBase = ($latestTag -split '-')[0]
        $isNewer = ([version]$latBase -gt [version]$curBase)
    } catch {
        $isNewer = ($latestTag -ne $currentVer)
    }

    if (-not $isNewer) {
        if (-not $SilentIfLatest) {
            Write-Status -Level "OK" -Message "目前已是最新版本 (v$currentVer)。"
            Wait-UserPause -Message "<< 按 Enter 進入主選單 >>"
        }
        return
    }

    Write-Host ""
    Write-Status -Level "INFO" -Message "發現 PortableDEV 新版本！目前版本：v$currentVer  →  最新版本：v$latestTag"
    if ($release.name) {
        Write-Host "       更新說明：$($release.name)" -ForegroundColor Gray
    }

    if (-not (Confirm-CursorYesNo -Prompt "是否立即下載最新版本？" -DefaultYes $true)) {
        Write-Status -Level "WARN" -Message "已略過此次更新。"
        Wait-UserPause -Message "<< 按 Enter 進入主選單 >>"
        return
    }

    $isPackedBat = (-not [string]::IsNullOrWhiteSpace($env:PORTABLE_DEV_FILE)) -and (Test-Path $env:PORTABLE_DEV_FILE)
    $asset = $null

    if ($isPackedBat) {
        $asset = @($release.assets) | Where-Object { $_.name -like "PortableDEV_*.bat" } | Select-Object -First 1
    }

    if (-not $asset) {
        $asset = @($release.assets) | Select-Object -First 1
    }

    if (-not $asset) {
        Write-Status -Level "WARN" -Message "此 Release 沒有可直接下載的附件，將開啟 GitHub Releases 頁面。"
        Start-Process "https://github.com/$repo/releases/latest"
        Wait-UserPause -Message "<< 按 Enter 進入主選單 >>"
        return
    }

    $targetDir = if ($isPackedBat) { Split-Path -Parent $env:PORTABLE_DEV_FILE } else { $RootDir }
    $outPath   = Join-Path $targetDir $asset.name
    $tmpPath   = "$outPath.tmp"

    Write-Status -Level "INFO" -Message "正在下載 $($asset.name)..."
    & curl.exe -L -f -C - --progress-bar "$($asset.browser_download_url)" -o "$tmpPath"

    if ($LASTEXITCODE -eq 0 -and (Test-Path $tmpPath) -and ((Get-Item $tmpPath).Length -gt 0)) {
        if (Test-Path $outPath) { Remove-Item $outPath -Force -ErrorAction SilentlyContinue }
        Move-Item -Path $tmpPath -Destination $outPath -Force

        Write-Host ""
        Write-Status -Level "OK" -Message "新版已下載至：$outPath"
        Write-Host "       下載資料夾：$targetDir" -ForegroundColor Cyan
        Write-Host "       請關閉目前這個舊版視窗，改執行上方路徑的新版檔案即可。" -ForegroundColor Yellow
        Wait-UserPause -Message "<< 按 Enter 關閉目前視窗 >>"
        exit 0
    } else {
        Write-Status -Level "ERR" -Message "下載失敗，請稍後再試或手動至 GitHub 下載。"
        Wait-UserPause -Message "<< 按 Enter 進入主選單 >>"
    }
}