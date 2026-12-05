param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "claude", [string]$Mode = "install")
$ErrorActionPreference = "Stop"

$meta     = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$arch     = Get-SystemArch
$platform = if ($arch -eq "arm64") { "win32-arm64" } else { "win32-x64" }
$baseUrl  = "https://downloads.claude.ai/claude-code-releases"

# 1. 向 Anthropic 官方發布端點查詢最新版本（純文字版本號）
try {
    $verRaw = Invoke-RestMethod -Uri "$baseUrl/latest" -TimeoutSec 20
} catch {
    throw "無法連線至 Claude Code 官方發布端點: $($_.Exception.Message)"
}
$version = ([string]$verRaw).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+') {
    throw "Claude Code 官方端點回傳了非預期的版本內容（可能為網路代理或錯誤頁面）。"
}

$downloadUrl = "$baseUrl/$version/$platform/claude.exe"
if ($Mode -eq "query") { return @{ Version = $version; Url = $downloadUrl } }

# 2. 已是最新版本則略過
$installedVer = Get-InstalledToolVersion -RootDir $RootDir -ToolKey $ToolKey
if ($installedVer -and ($installedVer -eq $version) -and (Test-ToolInstalled -RootDir $RootDir -ToolKey $ToolKey)) {
    Write-Status -Level "SKIP" -Message "$($meta.Name) 已是最新版本 ($version)，跳過下載。"
    return
}

# 3. 取得官方 manifest 內的 SHA-256 校驗碼
$expectedHash = ""
try {
    $manifest = Invoke-RestMethod -Uri "$baseUrl/$version/manifest.json" -TimeoutSec 20
    $platProp = $manifest.platforms.PSObject.Properties[$platform]
    if ($null -eq $platProp) { throw "manifest 內找不到平台 [$platform]" }
    $expectedHash = ([string]$platProp.Value.checksum).Trim().ToLowerInvariant()
} catch {
    throw "無法取得 Claude Code 校驗資訊: $($_.Exception.Message)"
}
if ($expectedHash -notmatch '^[0-9a-f]{64}$') {
    throw "Claude Code manifest 中的 SHA-256 校驗碼格式異常，已中止安裝。"
}

# 4. 下載（支援斷點續傳與本地快取）並驗證
$cacheName = "claude-$version-$platform.exe"
$pkgFile   = Invoke-ResumableDownload -Url $downloadUrl -DestinationDir (Join-Path $RootDir "apps") -FileName $cacheName -DisplayName "$($meta.Name) $version" -KeepInCache

$actualHash = (Get-FileHash -LiteralPath $pkgFile -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actualHash -ne $expectedHash) {
    Remove-Item -LiteralPath $pkgFile -Force -ErrorAction SilentlyContinue
    throw "Claude Code 檔案 SHA-256 校驗失敗（已刪除快取檔，請重試）。預期: $expectedHash，實際: $actualHash"
}
Write-Status -Level "OK" -Message "SHA-256 校驗通過。"

# 5. 安裝為 apps\ClaudeCode\claude.exe（原生獨立執行檔，無需 Node.js）
Install-DirectCopyPackage `
    -RootDir $RootDir `
    -ToolKey $ToolKey `
    -DirName $meta.Dir `
    -SourcePath $pkgFile `
    -TargetExeName "claude.exe" `
    -Version $version

Write-Status -Level "INFO" -Message "首次使用請於 PowerShell / CMD 環境輸入 claude 完成登入，或在 data\agent.env 設定 ANTHROPIC_API_KEY。"
