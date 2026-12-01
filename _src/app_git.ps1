param([string]$RootDir, [string]$ToolKey = "git", [string]$Mode = "install")
$ErrorActionPreference = "Stop"
if (-not (Get-Module -Name "ui_menu"))  { Import-Module (Join-Path $PSScriptRoot "ui_menu.psm1") -Global }
if (-not (Get-Module -Name "sys_core")) { Import-Module (Join-Path $PSScriptRoot "sys_core.psm1") -Global }

$meta = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey

$tag = Get-GitHubLatestTag -Repo "git-for-windows/git"
$ver = ($tag -replace '^v', '' -replace '\.windows\.\d+$', '')

$arch      = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
$archToken = if ($arch -eq "ARM64") { "arm64" } else { "64-bit" }

# 從 GitHub expanded_assets 頁面動態解析真實下載路徑（繞過 API 限流且不受檔名微調影響）
$assetsHtml = (Invoke-WebRequest "https://github.com/git-for-windows/git/releases/expanded_assets/$tag" -UseBasicParsing).Content
if ($assetsHtml -match "href=`"(/git-for-windows/git/releases/download/[^`"]+/PortableGit-[^`"]+-$archToken\.7z\.exe)`"") {
    $url = "https://github.com$($Matches[1])"
} else {
    throw "無法在 Git for Windows ($tag) 發行頁面找到對應 $archToken 的 PortableGit 安裝檔"
}

if ($Mode -eq "query") { return @{ Version = $ver; Url = $url } }

$sevenZip  = Get-7ZipPath -RootDir $RootDir
$pkgFile   = Get-CachedPackage -RootDir $RootDir -Url $url -FileName "git-$ver.7z.exe" -DisplayName "$($meta.Name) $ver"
$targetDir = Join-Path $RootDir "apps\$($meta.Dir)"

Clear-ToolDirectory -TargetDir $targetDir
Write-Status -Level "INFO" -Message "正在解壓縮 $($meta.Name)..."
& $sevenZip x $pkgFile "-o$targetDir" -y | Out-Null

Write-Status -Level "INFO" -Message "執行 Git 初始化..."
$gitBash = Join-Path $targetDir "git-bash.exe"
Start-Process -FilePath $gitBash -ArgumentList "--no-needs-console", "--hide", "--no-cd", "--command=post-install.bat" -Wait

Complete-ToolInstall -RootDir $RootDir -DirName $meta.Dir -Version $ver