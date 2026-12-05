param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "android", [string]$Mode = "install")
$ErrorActionPreference = "Stop"

$meta    = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$repoUrl = "https://dl.google.com/android/repository/repository2-1.xml"

try {
    $xmlText = (Invoke-WebRequest -Uri $repoUrl -UseBasicParsing).Content
} catch {
    throw "無法連線至 Google Android 官方倉庫: $($_.Exception.Message)"
}

$pkgPattern = '(?s)<remotePackage path="cmdline-tools;latest">.*?<revision>\s*<major>(\d+)</major>\s*<minor>(\d+)</minor>\s*<micro>(\d+)</micro>.*?(commandlinetools-win-(\d+)_latest\.zip)'
$m = [regex]::Match($xmlText, $pkgPattern)

if (-not $m.Success) {
    $fallbackMatches = [regex]::Matches($xmlText, 'commandlinetools-win-(\d+)_latest\.zip')
    if ($fallbackMatches.Count -eq 0) {
        throw "無法從 Android 官方倉庫 XML 解析 Command-line Tools 版本"
    }
    $latestMatch = $fallbackMatches | Sort-Object { [int]$_.Groups[1].Value } -Descending | Select-Object -First 1
    $zipName     = $latestMatch.Value
    $buildNum    = $latestMatch.Groups[1].Value
    $version     = "$buildNum"
} else {
    $verSem   = "$($m.Groups[1].Value).$($m.Groups[2].Value).$($m.Groups[3].Value)"
    $zipName  = $m.Groups[4].Value
    $buildNum = $m.Groups[5].Value
    $version  = "$verSem ($buildNum)"
}

$downloadUrl = "https://dl.google.com/android/repository/$zipName"
if ($Mode -eq "query") { return @{ Version = $version; Url = $downloadUrl } }

$installedVer = Get-InstalledToolVersion -RootDir $RootDir -ToolKey $ToolKey
if ($installedVer -and ($installedVer -eq $version)) {
    Write-Status -Level "SKIP" -Message "$($meta.Name) 已是最新版本 ($version)，跳過下載。"
    return
}

$targetDir   = Join-Path $RootDir "apps\$($meta.Dir)"
$zipPath     = Invoke-ResumableDownload -Url $downloadUrl -DestinationDir (Join-Path $RootDir "apps") -FileName "android-cmdline-$buildNum.zip" -DisplayName "$($meta.Name) $version" -KeepInCache
$tempExtract = Join-Path $RootDir "apps\_cache\tmp_android_$(Get-Random)"

try {
    Write-Status -Level "INFO" -Message "正在解壓縮 $($meta.Name) $version..."
    Expand-PortableArchive -ArchivePath $zipPath -DestinationDir $tempExtract -RootDir $RootDir

    Clear-ToolDirectory -TargetDir $targetDir
    $cmdlineLatestDir = Join-Path $targetDir "cmdline-tools\latest"
    New-Item -ItemType Directory -Path $cmdlineLatestDir -Force | Out-Null

    $extractedInner = Join-Path $tempExtract "cmdline-tools"
    if (Test-Path -LiteralPath $extractedInner) {
        Get-ChildItem -LiteralPath $extractedInner -Force | Move-Item -Destination $cmdlineLatestDir -Force
    } else {
        Get-ChildItem -LiteralPath $tempExtract -Force | Move-Item -Destination $cmdlineLatestDir -Force
    }
} finally {
    if (Test-Path -LiteralPath $tempExtract) { Remove-Item -LiteralPath $tempExtract -Recurse -Force -ErrorAction SilentlyContinue }
}

$sdkManagerBat = Join-Path $targetDir "cmdline-tools\latest\bin\sdkmanager.bat"
if (Test-Path -LiteralPath $sdkManagerBat) {
    $jdk17Dir = Join-Path $RootDir "apps\OpenJDK17"
    if (Test-Path -LiteralPath $jdk17Dir) {
        $env:JAVA_HOME = $jdk17Dir
        $env:Path      = "$jdk17Dir\bin;$env:Path"
    }
    $env:ANDROID_HOME     = $targetDir
    $env:ANDROID_SDK_ROOT = $targetDir

    Write-Status -Level "INFO" -Message "正在透過 sdkmanager 安裝最新 platform-tools (ADB / Fastboot)..."
    ("y`r`n" * 10) | & $sdkManagerBat "--sdk_root=$targetDir" "platform-tools" | Out-Null
}

Complete-ToolInstall -RootDir $RootDir -ToolKey $ToolKey -Version $version

