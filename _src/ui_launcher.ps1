$ErrorActionPreference = "Stop"
$RootDir = if ($env:PORTABLE_DEV_ROOT) { $env:PORTABLE_DEV_ROOT } else { Split-Path -Parent $PSScriptRoot }
$env:PORTABLE_DEV_ROOT = $RootDir

if (-not (Get-Module -Name "ui_menu"))   { Import-Module (Join-Path $PSScriptRoot "ui_menu.psm1") -Global }
if (-not (Get-Module -Name "sys_core")) { Import-Module (Join-Path $PSScriptRoot "sys_core.psm1") -Global }

Initialize-PortableDirs -RootDir $RootDir

function Sync-VSCodeSettings {
    param(
        [string]$RootDir,
        [string]$UserConfigDir,
        [string]$WorkspaceDir
    )
    $settingsFile  = Join-Path $UserConfigDir "settings.json"
    $uvPyRoot      = Join-Path $RootDir "data\.uv\python"
    $uvPyExe       = Get-UvPythonExe -RootDir $RootDir
    $pythonExePath = if ($uvPyExe) { [System.IO.Path]::GetFullPath($uvPyExe.FullName) } else { "python" }

    $cfg = if (Test-Path $settingsFile) {
        try { Get-Content $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { [PSCustomObject]@{} }
    } else {
        [PSCustomObject]@{}
    }

    if (-not [string]::IsNullOrWhiteSpace($env:JAVA_HOME) -and (Test-Path $env:JAVA_HOME)) {
        $javaHomePath = [System.IO.Path]::GetFullPath($env:JAVA_HOME)
        $cfg | Add-Member -MemberType NoteProperty -Name "java.jdt.ls.java.home" -Value $javaHomePath -Force
        $cfg | Add-Member -MemberType NoteProperty -Name "java.configuration.runtimes" -Value @(
            [PSCustomObject]@{ name = "JavaSE-25"; path = $javaHomePath; default = $true }
        ) -Force
    } else {
        $cfg.PSObject.Properties.Remove("java.jdt.ls.java.home")
        $cfg.PSObject.Properties.Remove("java.configuration.runtimes")
    }

    if (Test-Path $uvPyRoot) {
        $cfg | Add-Member -MemberType NoteProperty -Name "python-envs.globalSearchPaths" -Value @([System.IO.Path]::GetFullPath($uvPyRoot)) -Force
    }
    $cfg | Add-Member -MemberType NoteProperty -Name "python-envs.defaultEnvManager" -Value "ms-python.python:system" -Force
    $cfg | Add-Member -MemberType NoteProperty -Name "python.defaultInterpreterPath" -Value $pythonExePath -Force
    $cfg | Add-Member -MemberType NoteProperty -Name "python.terminal.activateEnvironment" -Value $true -Force

    $cfg | Add-Member -MemberType NoteProperty -Name "terminal.integrated.inheritEnv" -Value $true -Force
    $cfg | Add-Member -MemberType NoteProperty -Name "terminal.integrated.cwd" -Value $WorkspaceDir -Force
    $cfg | Add-Member -MemberType NoteProperty -Name "powershell.enableProfileLoading" -Value $false -Force
    $cfg | Add-Member -MemberType NoteProperty -Name "update.mode" -Value "none" -Force
    $cfg | Add-Member -MemberType NoteProperty -Name "telemetry.telemetryLevel" -Value "off" -Force

    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($settingsFile, ($cfg | ConvertTo-Json -Depth 5), $utf8NoBom)
}

function Start-PortableVSCode {
    param(
        [string]$RootDir,
        [string]$WorkspaceDir
    )
    $vscodeMeta = Get-ToolMeta -RootDir $RootDir -ToolKey "vscode"
    $codeExe    = Join-Path $RootDir "apps\$($vscodeMeta.Dir)\Code.exe"
    $vsPaths    = Initialize-VSCodeConfig -RootDir $RootDir

    Sync-VSCodeSettings -RootDir $RootDir -UserConfigDir $vsPaths.UserConfigDir -WorkspaceDir $WorkspaceDir

    $pathMarker    = Join-Path $vsPaths.DataDir "last_root.txt"
    $lastRoot      = if (Test-Path $pathMarker) { (Get-Content $pathMarker -First 1).Trim() } else { "" }
    $langPackCache = Join-Path $vsPaths.UserDataDir "languagepacks.json"

    if ($lastRoot -ne $RootDir) {
        Write-Status -Level "INFO" -Message "偵測到首次啟動或路徑變更，正在初始化 VS Code 語系快取..."
        Remove-Item (Join-Path $vsPaths.UserDataDir "clp") -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $langPackCache -Force -ErrorAction SilentlyContinue
        Remove-Item (Join-Path $vsPaths.UserConfigDir "globalStorage\state.vscdb*") -Force -ErrorAction SilentlyContinue
        Remove-Item (Join-Path $vsPaths.UserConfigDir "workspaceStorage") -Recurse -Force -ErrorAction SilentlyContinue

        if (Test-Path $codeExe) {
            $proc = Start-Process -FilePath $codeExe -ArgumentList "--user-data-dir `"$($vsPaths.UserDataDir)`"", "--extensions-dir `"$($vsPaths.ExtensionsDir)`"", "--locale zh-tw" -PassThru -WindowStyle Minimized
            for ($i = 0; $i -lt 20; $i++) {
                Start-Sleep -Milliseconds 500
                if (Test-Path $langPackCache) {
                    Start-Sleep -Seconds 1
                    break
                }
            }
            if ($proc -and -not $proc.HasExited) {
                Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                Get-Process -Name "Code" -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $codeExe } | Stop-Process -Force -ErrorAction SilentlyContinue
            }
        }

        Set-Content -Path $pathMarker -Value $RootDir -Encoding UTF8
    }

    Write-Status -Level "INFO" -Message "2 秒後自動啟動 VS Code..."
    Start-Sleep -Seconds 2

    $argStr = "/c start `"`" `"$codeExe`" `"$WorkspaceDir`" --user-data-dir `"$($vsPaths.UserDataDir)`" --extensions-dir `"$($vsPaths.ExtensionsDir)`" --locale zh-tw"
    Start-Process -FilePath "cmd.exe" -ArgumentList $argStr -WorkingDirectory $WorkspaceDir -WindowStyle Hidden
}

function Get-EnvironmentSummary {
    param([string]$RootDir)
    $toolsCfg    = Get-ToolsConfig -RootDir $RootDir
    $stateCache  = Get-ToolState -RootDir $RootDir
    $orderedKeys = @($toolsCfg.Keys | Sort-Object { if ($toolsCfg[$_].Order) { $toolsCfg[$_].Order } else { 999 } })

    $enabledTools  = @()
    $enabledAgents = @()

    foreach ($k in $orderedKeys) {
        if (Test-ToolEnabled -RootDir $RootDir -ToolKey $k -StateCache $stateCache) {
            $meta = $toolsCfg[$k]
            $enabledTools += $meta.Name
            if ($meta.Category -eq "Agent") {
                $enabledAgents += $meta.Name
            }
        }
    }

    return @{
        TotalTools = $toolsCfg.Count
        EnabledCnt = $enabledTools.Count
        AgentsText = if ($enabledAgents.Count -gt 0) { $enabledAgents -join "、" } else { "無（可至管理中心安裝或啟用）" }
    }
}

$isSingleFileMode = [bool]$global:PortableCoreSourceB64

while ($true) {
    $appCfg  = Get-AppConfig -RootDir $RootDir
    $appVer  = Get-AppVersion -RootDir $RootDir
    $summary = Get-EnvironmentSummary -RootDir $RootDir
    $Host.UI.RawUI.WindowTitle = "$($appCfg.AppName) v$appVer (Portable Dev)"

    Show-Header -Subtitle "主選單" -RootDir $RootDir
    Write-Host "  環境狀態：已啟用 $($summary.EnabledCnt) / $($summary.TotalTools) 項工具" -ForegroundColor DarkCyan
    Write-Host "  已啟用代理：$($summary.AgentsText)" -ForegroundColor DarkCyan
    Write-Host (Get-LineDivider) -ForegroundColor DarkGray
    Write-Host "  [1] VS Code"
    Write-Host "  [2] CMD 控制台"
    Write-Host "  [3] PowerShell"
    Write-Host "  [4] Android 除錯"
    Write-Host ""
    Write-Host "  [U] 工具管理中心" -ForegroundColor Yellow

    Show-Footer -HintText " [0] 離開系統"
    $choice = (Read-Host "請選擇啟動項目 [0-4 / U]").Trim()

    if ($choice -eq "0") { exit }
    if ($choice -ieq "U") {
        & (Join-Path $PSScriptRoot "ui_updater.ps1")
        continue
    }

    try {
        $profileMap = @{
            "1" = @{
                Title    = "Portable VS Code"
                Tools    = @("git", "jdk25", "uv", "nodejs", "agy", "codex", "opencode", "vscode")
                Required = @("vscode")
            }
            "2" = @{
                Title    = "Portable Dev CMD"
                Tools    = @("git", "jdk25", "uv", "nodejs", "agy", "codex", "opencode")
                Required = @()
            }
            "3" = @{
                Title    = "Portable Dev PS"
                Tools    = @("git", "jdk25", "uv", "nodejs", "agy", "codex", "opencode")
                Required = @()
            }
            "4" = @{
                Title    = "Portable Android Debug [JDK 17]"
                Tools    = @("git", "jdk17", "uv", "nodejs", "android")
                Required = @("android", "jdk17")
            }
        }

        if (-not $profileMap.ContainsKey($choice)) { continue }

        $selected = $profileMap[$choice]
        Write-Host ""
        Write-Status -Level "INFO" -Message "正在掛載 $($selected.Title)..."
        $mountedTools = @(Mount-PortableProfile -RootDir $RootDir -ToolKeys $selected.Tools -RequiredTools $selected.Required)
        Test-PortableEnvironment -RootDir $RootDir -MountedToolKeys $mountedTools

        $toolsCfg      = Get-ToolsConfig -RootDir $RootDir
        $mountedAgents = @($mountedTools | Where-Object { $toolsCfg[$_].Category -eq "Agent" } | ForEach-Object { $toolsCfg[$_].Name })
        if ($mountedAgents.Count -gt 0) {
            Write-Status -Level "INFO" -Message "本次已掛載 AI Agent：$($mountedAgents -join '、')"
        }

        $wsDir = Join-Path $RootDir "workspace"
        Set-Location $wsDir

        switch ($choice) {
            "1" {
                Start-PortableVSCode -RootDir $RootDir -WorkspaceDir $wsDir
                exit
            }
            "2" {
                Write-Status -Level "INFO" -Message "已進入 CMD 控制台（輸入 exit 可返回主選單）`n"
                cmd.exe /k "title $($selected.Title)"
            }
            { $_ -in "3", "4" } {
                if ($choice -eq "4") {
                    $realHostProfile   = [Environment]::GetFolderPath("UserProfile")
                    $hostAndroidDir    = Join-Path $realHostProfile ".android"
                    $sandboxAndroidDir = Join-Path $RootDir "data\.android"

                    if (-not (Test-Path $sandboxAndroidDir)) {
                        New-Item -ItemType Directory -Path $sandboxAndroidDir -Force | Out-Null
                    }

                    $needLink = $true
                    if (Test-Path -LiteralPath $hostAndroidDir) {
                        $item = Get-Item -LiteralPath $hostAndroidDir -Force
                        if ($item.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) {
                            if ($item.Target -contains $sandboxAndroidDir) {
                                $needLink = $false
                            } else {
                                cmd /c rmdir "`"$hostAndroidDir`"" 2>$null | Out-Null
                            }
                        } else {
                            & adb kill-server 2>$null | Out-Null
                            Copy-Item -Path (Join-Path $hostAndroidDir "*") -Destination $sandboxAndroidDir -Recurse -Force -ErrorAction SilentlyContinue
                            Remove-Item -Path $hostAndroidDir -Recurse -Force -ErrorAction SilentlyContinue
                        }
                    }

                    if ($needLink) {
                        cmd /c mklink /J "`"$hostAndroidDir`"" "`"$sandboxAndroidDir`"" 2>$null | Out-Null

                        if (-not (Test-Path -LiteralPath $hostAndroidDir)) {
                            New-Item -ItemType Directory -Path $hostAndroidDir -Force | Out-Null
                            Copy-Item -Path (Join-Path $sandboxAndroidDir "adbkey*") -Destination $hostAndroidDir -Force -ErrorAction SilentlyContinue
                        }
                    }
                }

                Write-Status -Level "OK" -Message "已進入 PowerShell 環境（輸入 exit 可返回主選單）`n"
                powershell.exe -NoLogo -NoProfile -NoExit -Command "`$Host.UI.RawUI.WindowTitle = '$($selected.Title)'"
            }
        }
    } catch {
        Write-Host ""
        Write-Status -Level "ERR" -Message $_.Exception.Message
        Wait-UserPause
    }
}