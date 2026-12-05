param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "vscode", [string]$Mode = "install")
$ErrorActionPreference = "Stop"

$meta   = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$vsArch = if ((Get-SystemArch) -eq "arm64") { "win32-arm64-archive" } else { "win32-x64-archive" }

$api = Invoke-RestMethod "https://update.code.visualstudio.com/api/update/$vsArch/stable/latest"
$ver = $api.productVersion
$url = $api.url

if ($Mode -eq "query") { return @{ Version = $ver; Url = $url } }

$pkgFile   = Invoke-ResumableDownload -Url $url -DestinationDir (Join-Path $RootDir "apps") -FileName "vscode-$ver-$vsArch.zip" -DisplayName "$($meta.Name) $ver" -KeepInCache
$targetDir = Join-Path $RootDir "apps\$($meta.Dir)"

Install-DirectArchivePackage -RootDir $RootDir -ToolKey $ToolKey -DirName $meta.Dir -ArchivePath $pkgFile -Version $ver -SkipComplete

Set-SandboxEnvironment -RootDir $RootDir
$vsPaths = if (Get-Command "Invoke-SvcRuntime" -ErrorAction SilentlyContinue) {
    Invoke-SvcRuntime -RootDir $RootDir -Target "vscode" -Action "init"
} else {
    & (Join-Path $PSScriptRoot "svc_runtime.ps1") -RootDir $RootDir -Target "vscode" -Action "init"
}

$env:VSCODE_PORTABLE = $vsPaths.DataDir
$codeCmd = Join-Path $targetDir "bin\code.cmd"

$prevErrPref = $ErrorActionPreference
$ErrorActionPreference = "Continue"
try {
    $installedExts = & $codeCmd --user-data-dir "$($vsPaths.UserDataDir)" --extensions-dir "$($vsPaths.ExtensionsDir)" --list-extensions 2>&1 | Out-String

    $extensions = @(
        "MS-CEINTL.vscode-language-pack-zh-hant",
        "ms-python.python"
    )

    foreach ($ext in $extensions) {
        if ($installedExts -match [regex]::Escape($ext)) {
            Write-Status -Level "SKIP" -Message "擴充套件已存在: $ext"
        } else {
            Write-Status -Level "INFO" -Message "正在安裝擴充套件: $ext ..."
            & $codeCmd --user-data-dir "$($vsPaths.UserDataDir)" --extensions-dir "$($vsPaths.ExtensionsDir)" --install-extension $ext --force
        }
    }
} finally {
    $ErrorActionPreference = $prevErrPref
}

Complete-ToolInstall -RootDir $RootDir -ToolKey $ToolKey -Version $ver

