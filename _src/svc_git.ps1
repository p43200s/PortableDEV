# ==============================================================================
# svc_git.ps1 - Git 認證與 GitHub 多帳號管理（固定 Git Credential Manager、帳號登入／登出、repo 綁定帳號）
# 函式皆宣告為 global:，開發模式由 ui_launcher.ps1 dot-source，單檔模式由 dev_build.ps1 直接合併
# ------------------------------------------------------------------------------
# Portable Git 的系統層設定（apps\PortableGit\etc\gitconfig）為 credential.helper = helper-selector，
# 第一次存取遠端時會跳出選單；若選到 wincred，token 會寫入主機的 Windows 認證管理員而離開沙盒。
# 因此在沙盒全域設定 data\.gitconfig 先以空值清除上層 helper，再固定為 manager（GCM，以 DPAPI 檔存於 data\.gcm\store）。
# ==============================================================================

function global:Get-PortableGitExe {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $meta = (Get-ToolsConfig -RootDir $RootDir)["git"]
    $exe  = Join-Path $RootDir "apps\$($meta.Dir)\cmd\git.exe"
    if (Test-Path -LiteralPath $exe) { return $exe }
    return $null
}

function global:Get-GitGlobalConfigPath {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    return (Join-Path $RootDir "data\.gitconfig")
}

# 主程式本身呼叫 git / GCM 時也套用沙盒的 GCM 設定（與 Mount-PortableProfile 掛載 git 時相同）
function global:Set-GitCredentialEnv {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $meta    = (Get-ToolsConfig -RootDir $RootDir)["git"]
    $dataDir = Join-Path $RootDir "data"
    if ($meta.Env) {
        foreach ($k in $meta.Env.Keys) {
            [Environment]::SetEnvironmentVariable($k, $meta.Env[$k].Replace("{DATA}", $dataDir), "Process")
        }
    }
}

# 執行 git 並收集輸出（PowerShell 5.1 在 ErrorActionPreference=Stop 時，原生程式寫入 stderr 會被當成例外，故於此區域改為 Continue）
function global:Invoke-PortableGit {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string[]]$GitArgs, [switch]$MergeStderr)
    $ErrorActionPreference = "Continue"
    $git = Get-PortableGitExe -RootDir $RootDir
    if (-not $git) { return @{ Code = -1; Out = @() } }
    Set-GitCredentialEnv -RootDir $RootDir
    # GCM 的 github list 把結果寫到 stderr，需合併收集
    $out = if ($MergeStderr) { & $git @GitArgs 2>&1 } else { & $git @GitArgs 2>$null }
    return @{ Code = $LASTEXITCODE; Out = @($out | ForEach-Object { [string]$_ } | Where-Object { $_.Trim() }) }
}

# 互動式指令（GCM 登入會開瀏覽器或要求輸入）：直接繼承主控台，避免選單收集輸出後 GCM 判定為非互動
function global:Start-PortableGitInteractive {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string[]]$GitArgs)
    $git = Get-PortableGitExe -RootDir $RootDir
    if (-not $git) { throw "尚未安裝 Portable Git，請先至 [U] 工具管理中心安裝。" }
    Set-GitCredentialEnv -RootDir $RootDir
    $argLine = ($GitArgs | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join " "

    # 瀏覽器登入：GCM 以系統預設瀏覽器開啟網址，瀏覽器會繼承本程序的環境變數。Chrome / Edge 依 USERPROFILE / LOCALAPPDATA 決定使用者設定檔，
    # 沙盒值會另開一個空白設定檔的瀏覽器（未登入 GitHub，視窗也可能在背景），使登入卡住。
    # 因此只在 GCM 執行期間把設定檔相關變數暫時還原為主機值（Set-SandboxEnvironment 記錄的 PORTABLE_HOST_*）；
    # HOME（git 讀 data\.gitconfig）與 GCM_* 儲存位置仍指向 data。
    $saved = @{}
    foreach ($k in "USERPROFILE", "APPDATA", "LOCALAPPDATA") {
        $hostVal = [Environment]::GetEnvironmentVariable("PORTABLE_HOST_$k", "Process")
        if (-not $hostVal) { continue }
        $saved[$k] = [Environment]::GetEnvironmentVariable($k, "Process")
        [Environment]::SetEnvironmentVariable($k, $hostVal, "Process")
    }
    try {
        $p = Start-Process -FilePath $git -ArgumentList $argLine -NoNewWindow -Wait -PassThru
        return $p.ExitCode
    } finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k], "Process") }
    }
}

# ==============================================================================
# credential.helper 固定為 GCM
# ==============================================================================

# GCM 包裝：git 每次呼叫 credential helper（含 git push 時自動跳出的登入）都以主機的 USERPROFILE / APPDATA / LOCALAPPDATA 執行 GCM，
# 使 GCM 開啟的是使用者平常的瀏覽器；變數由啟動器設定（PORTABLE_HOST_*），未經啟動器執行 git 時維持原值。
# 只用環境變數、不含絕對路徑，隨身碟換磁碟代號或換電腦都不需重寫。
$global:PortableGcmHelper = '!f() { USERPROFILE="${PORTABLE_HOST_USERPROFILE:-$USERPROFILE}" APPDATA="${PORTABLE_HOST_APPDATA:-$APPDATA}" LOCALAPPDATA="${PORTABLE_HOST_LOCALAPPDATA:-$LOCALAPPDATA}" git credential-manager "$@"; }; f'
$global:PortableGcmMarker = "# PortableDEV:"

# 寫入 data\.gitconfig：先以空值清除系統層 helper-selector，再指定 GCM 包裝。
# 一般啟動只在沙盒全域設定尚未指定 helper、或是 PortableDEV 寫入的舊版設定時寫入（尊重使用者自訂）；-Force 會移除既有 helper 後重寫。
function global:Initialize-GitCredentialConfig {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [switch]$Force)
    if (-not (Get-PortableGitExe -RootDir $RootDir)) { return $false }
    $cfgPath = Get-GitGlobalConfigPath -RootDir $RootDir

    $existing = Invoke-PortableGit -RootDir $RootDir -GitArgs @("config", "--file", $cfgPath, "--get-all", "credential.helper")
    if ($existing.Code -eq 0 -and -not $Force) {
        $current = @($existing.Out | Where-Object { $_.Trim() })
        if ($current.Count -eq 1 -and $current[0] -eq $global:PortableGcmHelper) { return $false }   # 已是最新設定
        $ownBlock = (Test-Path -LiteralPath $cfgPath) -and ([System.IO.File]::ReadAllText($cfgPath).Contains($global:PortableGcmMarker))
        if (-not $ownBlock) { return $false }   # 使用者自訂的 helper，不覆寫
    }
    if ($existing.Code -eq 0) {
        [void](Invoke-PortableGit -RootDir $RootDir -GitArgs @("config", "--file", $cfgPath, "--unset-all", "credential.helper"))
        # 移除 helper 後 [credential] 若已無其他設定，整段刪除，避免重寫時留下重複的空區段
        $rest = Invoke-PortableGit -RootDir $RootDir -GitArgs @("config", "--file", $cfgPath, "--get-regexp", '^credential\.[^.]+$')
        if ($rest.Code -ne 0) {
            [void](Invoke-PortableGit -RootDir $RootDir -GitArgs @("config", "--file", $cfgPath, "--remove-section", "credential"))
        }
    }

    # 空值參數在 PowerShell 5.1 傳給原生程式時會被丟棄，因此直接附加文字區段
    $text = if (Test-Path -LiteralPath $cfgPath) { [System.IO.File]::ReadAllText($cfgPath) } else { "" }
    if ($text -and -not $text.EndsWith("`n")) { $text += "`n" }
    $helperValue = '"' + ($global:PortableGcmHelper -replace '\\', '\\' -replace '"', '\"') + '"'
    $text += "[credential]`n" +
             "`t$($global:PortableGcmMarker) empty value resets system helper-selector so tokens stay in data\.gcm\store;`n" +
             "`t# GCM runs with host profile vars so sign-in opens your normal browser`n" +
             "`thelper =`n`thelper = $helperValue`n"
    [System.IO.File]::WriteAllText($cfgPath, $text, (New-Object System.Text.UTF8Encoding $false))
    return $true
}

# 依 git 的累加規則（空值重置清單）計算實際生效的 helper
function global:Get-GitCredentialStatus {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $r = Invoke-PortableGit -RootDir $RootDir -GitArgs @("config", "--show-scope", "--get-all", "credential.helper")
    if ($r.Code -eq -1) { return @{ Installed = $false; Ok = $false; Effective = @(); Text = "未安裝 Portable Git" } }

    $effective = [System.Collections.Generic.List[string]]::new()
    foreach ($line in $r.Out) {
        $val = ($line -split "`t", 2)[-1].Trim()
        if ($line -notmatch "`t") { $val = "" }   # 空值時 git 只輸出 scope
        if ($val -eq "") { $effective.Clear() } else { $effective.Add($val) }
    }
    $leak  = @($effective | Where-Object { $_ -match '^(wincred|helper-selector)$' -or $_ -match 'git-credential-wincred' })
    $ok    = ($effective.Count -gt 0) -and ($leak.Count -eq 0)
    $names = @($effective | ForEach-Object { if ($_ -eq $global:PortableGcmHelper) { "manager（PortableDEV 包裝）" } else { $_ } })
    $text  = if ($effective.Count -eq 0) { "未設定（不會保存登入）" }
             elseif ($leak.Count -gt 0) { "$($names -join ', ')（可能寫入主機認證管理員）" }
             else { "$($names -join ', ')" }
    return @{ Installed = $true; Ok = $ok; Effective = $effective.ToArray(); Text = $text }
}

# ==============================================================================
# GitHub 帳號與身分
# ==============================================================================

function global:Get-GitHubAccounts {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $r = Invoke-PortableGit -RootDir $RootDir -GitArgs @("credential-manager", "github", "list", "--no-ui") -MergeStderr
    if ($r.Code -ne 0) { return @() }
    # GitHub 帳號名稱只含英數與連字號；其他行（警告、提示訊息）略過
    return @($r.Out | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$' } | Select-Object -Unique)
}

function global:Get-GitConfigValue {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$Name, [string]$RepoDir = "")
    $gitArgs = if ($RepoDir) { @("-C", $RepoDir, "config", "--local", "--get", $Name) }
               else { @("config", "--file", (Get-GitGlobalConfigPath -RootDir $RootDir), "--get", $Name) }
    $r = Invoke-PortableGit -RootDir $RootDir -GitArgs $gitArgs
    if ($r.Code -eq 0 -and $r.Out.Count -gt 0) { return $r.Out[0].Trim() }
    return ""
}

function global:Set-GitConfigValue {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$Name, [string]$Value, [string]$RepoDir = "")
    $target = if ($RepoDir) { @("-C", $RepoDir, "config", "--local") }
              else { @("config", "--file", (Get-GitGlobalConfigPath -RootDir $RootDir)) }
    if ([string]::IsNullOrWhiteSpace($Value)) {
        [void](Invoke-PortableGit -RootDir $RootDir -GitArgs ($target + @("--unset", $Name)))
    } else {
        $r = Invoke-PortableGit -RootDir $RootDir -GitArgs ($target + @($Name, $Value))
        if ($r.Code -ne 0) { throw "寫入 $Name 失敗（git 結束代碼 $($r.Code)）" }
    }
}

function global:Get-WorkspaceRepos {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $ws = Join-Path $RootDir "workspace"
    return @(Get-ChildItem -LiteralPath $ws -Directory -ErrorAction SilentlyContinue |
             Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName ".git") } |
             Sort-Object Name)
}

# ==============================================================================
# Git / GitHub 帳號選單
# ==============================================================================

function global:Show-GitAccountMenu {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)

    if (-not (Get-PortableGitExe -RootDir $RootDir)) {
        Show-Screen -Subtitle "Git / GitHub 帳號" -RootDir $RootDir
        Write-Status -Level "WARN" -Message "尚未安裝 Portable Git，請先至 [U] 工具管理中心安裝。"
        Wait-UserPause
        return
    }
    [void](Initialize-GitCredentialConfig -RootDir $RootDir)

    $items = {
        $status = Get-GitCredentialStatus -RootDir $RootDir
        @(
            @{ Key = "1"; Label = "登入 GitHub 帳號"
               Desc = "以 Git Credential Manager 登入（瀏覽器、裝置碼或 Personal Access Token）；可重複執行加入多個帳號"
               Action = { Invoke-GitHubLogin -RootDir $RootDir } }
            @{ Key = "2"; Label = "登出 GitHub 帳號"
               Desc = "從 data\.gcm\store 移除選定帳號的 token"
               Action = { Invoke-GitHubLogout -RootDir $RootDir } }
            @{ Separator = $true }
            @{ Key = "3"; Label = "綁定 repo 使用的帳號"
               Desc = "為 workspace 內的 repo 指定 GitHub 帳號（credential.username），可一併設定該 repo 的提交者名稱與 Email"
               Action = { Invoke-GitRepoBind -RootDir $RootDir } }
            @{ Key = "4"; Label = "設定預設提交者身分"
               Desc = "寫入沙盒全域設定 data\.gitconfig 的 user.name / user.email（repo 未個別設定時使用）"
               Action = { Invoke-GitIdentitySetup -RootDir $RootDir } }
            @{ Key = "5"; Label = "修復認證設定$(if (-not $status.Ok) { '（建議執行）' })"
               Desc = "把 data\.gitconfig 的 credential.helper 重設為 manager，確保 token 只存在 data\.gcm\store"
               Action = { Invoke-GitCredentialRepair -RootDir $RootDir } }
        )
    }

    Invoke-InteractiveMenu -Subtitle "Git / GitHub 帳號" -RootDir $RootDir -ItemsProvider $items `
        -Buttons @(New-ExitButton) `
        -Header {
            $status   = Get-GitCredentialStatus -RootDir $RootDir
            $accounts = @(Get-GitHubAccounts -RootDir $RootDir)
            $name     = Get-GitConfigValue -RootDir $RootDir -Name "user.name"
            $email    = Get-GitConfigValue -RootDir $RootDir -Name "user.email"
            Write-InfoLine -Label "認證程式" -Value $status.Text -Color $(if ($status.Ok) { "Green" } else { "Yellow" })
            Write-InfoLine -Label "儲存位置" -Value "data\.gcm\store" -Color "Gray" -Note "DPAPI 加密，綁定本機 Windows 帳號；換電腦需重新登入"
            Write-InfoLine -Label "GitHub 帳號" -Value $(if ($accounts.Count -gt 0) { $accounts -join "、" } else { "（尚未登入）" }) -Color $(if ($accounts.Count -gt 0) { "White" } else { "DarkGray" })
            Write-InfoLine -Label "預設身分" -Value $(if ($name -or $email) { "$name <$email>" } else { "（未設定）" }) -Color $(if ($name -and $email) { "White" } else { "DarkGray" })
            if ($accounts.Count -gt 1) {
                Write-Host "  有多個帳號時，未綁定的 repo 在存取遠端時會詢問要使用哪個帳號。" -ForegroundColor DarkGray
            }
            Write-Host (Get-LineDivider) -ForegroundColor DarkCyan
        }
}

function global:Invoke-GitHubLogin {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    Show-Screen -Subtitle "登入 GitHub 帳號" -RootDir $RootDir
    [void](Initialize-GitCredentialConfig -RootDir $RootDir)
    Write-Host "  接下來 Git Credential Manager 會開啟登入視窗，可選擇瀏覽器、裝置碼或 Personal Access Token。" -ForegroundColor Gray
    Write-Host "  選「瀏覽器」會在你平常使用的瀏覽器開啟授權頁，並以該瀏覽器目前登入的 GitHub 帳號授權；" -ForegroundColor Gray
    Write-Host "  要加入其他帳號，請先在瀏覽器切換帳號，或改選裝置碼（Device code）並在無痕視窗登入。" -ForegroundColor Gray
    Write-Host "  token 仍只存於 data\.gcm\store。" -ForegroundColor Gray
    Write-Host ""
    $user = (Read-Host "  GitHub 帳號名稱（可留空，登入時再決定）").Trim()
    $gitArgs = @("credential-manager", "github", "login")
    $before  = @(Get-GitHubAccounts -RootDir $RootDir)
    if ($user) {
        $gitArgs += @("--username", $user)
        if ($before -contains $user) {
            if (-not (Confirm-CursorYesNo -Prompt "$user 已經登入，要重新驗證（更新 token）嗎？" -DefaultYes $false)) { return }
            $gitArgs += "--force"
        }
    }
    Write-Host ""
    Write-Host "  授權完成後瀏覽器會停在 http://127.0.0.1:xxxxx/?code=... 的空白頁，這是正常的，可直接關閉該分頁。" -ForegroundColor DarkGray
    Write-Host ""
    try {
        $code = Start-PortableGitInteractive -RootDir $RootDir -GitArgs $gitArgs
        Write-Host ""
        $after = @(Get-GitHubAccounts -RootDir $RootDir)
        if ($code -eq 0) {
            $added = @($after | Where-Object { $before -notcontains $_ })
            $msg   = if ($added.Count -gt 0) { "已加入：$($added -join '、')" } else { "登入完成" }
            Write-Status -Level "OK" -Message "$msg。目前帳號：$(if ($after.Count -gt 0) { $after -join '、' } else { '（無）' })"
        } else {
            Write-Status -Level "WARN" -Message "登入未完成（結束代碼 $code）"
        }
    } catch {
        Write-Status -Level "ERR" -Message $_.Exception.Message
    }
    Wait-UserPause
}

function global:Invoke-GitHubLogout {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $accounts = @(Get-GitHubAccounts -RootDir $RootDir)
    if ($accounts.Count -eq 0) {
        Show-Screen -Subtitle "登出 GitHub 帳號" -RootDir $RootDir
        Write-Status -Level "INFO" -Message "目前沒有已登入的 GitHub 帳號。"
        Wait-UserPause
        return
    }
    $i = 0
    $acct = Select-MenuOption -Subtitle "登出 GitHub 帳號" -RootDir $RootDir -Options @(
        $accounts | ForEach-Object { $i++; @{ Key = "$i"; Label = $_; Value = $_; Desc = "移除 $_ 的 token（綁定此帳號的 repo 下次存取遠端時需重新登入）" } }
    )
    if (-not $acct) { return }
    Show-Screen -Subtitle "登出 GitHub 帳號" -RootDir $RootDir
    if (-not (Confirm-CursorYesNo -Prompt "確定要登出 $acct？" -DefaultYes $false)) { return }
    $r = Invoke-PortableGit -RootDir $RootDir -GitArgs @("credential-manager", "github", "logout", $acct, "--no-ui")
    if ($r.Code -eq 0) { Write-Status -Level "OK" -Message "已登出 $acct" }
    else { Write-Status -Level "ERR" -Message "登出失敗（結束代碼 $($r.Code)）" }
    Wait-UserPause
}

function global:Invoke-GitRepoBind {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    $repos = @(Get-WorkspaceRepos -RootDir $RootDir)
    $i = 0
    $options = @($repos | ForEach-Object {
        $i++
        $bound = Get-GitConfigValue -RootDir $RootDir -RepoDir $_.FullName -Name "credential.username"
        @{ Key = "$i"; Label = "$($_.Name)$(if ($bound) { "  → $bound" })"; Value = $_.FullName
           Desc = $(if ($bound) { "目前綁定 $bound" } else { "尚未綁定帳號" }) }
    })
    $options += @{ Key = "P"; Label = "輸入其他路徑"; Value = "?"; Desc = "指定 workspace 以外或更深層的 repo 資料夾" }
    $repo = Select-MenuOption -Subtitle "選擇 repo" -RootDir $RootDir -Options $options
    if (-not $repo) { return }

    Show-Screen -Subtitle "綁定 repo 使用的帳號" -RootDir $RootDir
    if ($repo -eq "?") {
        $repo = (Read-Host "  repo 資料夾路徑").Trim().Trim('"')
        if (-not $repo) { return }
    }
    $top = Invoke-PortableGit -RootDir $RootDir -GitArgs @("-C", $repo, "rev-parse", "--show-toplevel")
    if ($top.Code -ne 0) {
        Write-Status -Level "ERR" -Message "不是 Git repo：$repo"
        Wait-UserPause
        return
    }
    $repo = $top.Out[0].Trim()

    $accounts = @(Get-GitHubAccounts -RootDir $RootDir)
    $i = 0
    $acctOptions = @($accounts | ForEach-Object { $i++; @{ Key = "$i"; Label = $_; Value = $_; Desc = "此 repo 存取 GitHub 時固定使用 $_" } })
    $acctOptions += @{ Key = "N"; Label = "輸入其他帳號名稱"; Value = "?"; Desc = "帳號尚未登入也可先綁定，第一次存取遠端時再登入" }
    $acctOptions += @{ Key = "X"; Label = "解除綁定"; Value = "-"; Desc = "移除此 repo 的 credential.username" }
    $acct = Select-MenuOption -Subtitle "選擇帳號：$(Split-Path -Leaf $repo)" -RootDir $RootDir -Options $acctOptions
    if (-not $acct) { return }

    Show-Screen -Subtitle "綁定 repo 使用的帳號" -RootDir $RootDir
    if ($acct -eq "?") {
        $acct = (Read-Host "  GitHub 帳號名稱").Trim()
        if (-not $acct) { return }
    }
    try {
        if ($acct -eq "-") {
            Set-GitConfigValue -RootDir $RootDir -RepoDir $repo -Name "credential.username" -Value ""
            Write-Status -Level "OK" -Message "已解除 $repo 的帳號綁定"
        } else {
            Set-GitConfigValue -RootDir $RootDir -RepoDir $repo -Name "credential.username" -Value $acct
            Write-Status -Level "OK" -Message "$repo → $acct"
            Write-Host ""
            Write-Host "  提交者身分（顯示在 commit 上，與登入帳號無關）；留空保持不變。" -ForegroundColor Gray
            $curName  = Get-GitConfigValue -RootDir $RootDir -RepoDir $repo -Name "user.name"
            $curEmail = Get-GitConfigValue -RootDir $RootDir -RepoDir $repo -Name "user.email"
            $name  = (Read-Host "  user.name（目前：$(if ($curName) { $curName } else { '未設定' })）").Trim()
            $email = (Read-Host "  user.email（目前：$(if ($curEmail) { $curEmail } else { '未設定' })）").Trim()
            if ($name)  { Set-GitConfigValue -RootDir $RootDir -RepoDir $repo -Name "user.name"  -Value $name }
            if ($email) { Set-GitConfigValue -RootDir $RootDir -RepoDir $repo -Name "user.email" -Value $email }
            if ($name -or $email) { Write-Status -Level "OK" -Message "已更新此 repo 的提交者身分" }
        }
    } catch {
        Write-Status -Level "ERR" -Message $_.Exception.Message
    }
    Wait-UserPause
}

function global:Invoke-GitIdentitySetup {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    Show-Screen -Subtitle "設定預設提交者身分" -RootDir $RootDir
    $curName  = Get-GitConfigValue -RootDir $RootDir -Name "user.name"
    $curEmail = Get-GitConfigValue -RootDir $RootDir -Name "user.email"
    Write-Host "  寫入 data\.gitconfig；個別 repo 的設定（[3] 綁定時輸入）優先。留空保持不變。" -ForegroundColor Gray
    Write-Host "  想隱藏 Email 可使用 GitHub 設定頁 Emails 中顯示的 noreply 地址。" -ForegroundColor Gray
    Write-Host ""
    $name  = (Read-Host "  user.name（目前：$(if ($curName) { $curName } else { '未設定' })）").Trim()
    $email = (Read-Host "  user.email（目前：$(if ($curEmail) { $curEmail } else { '未設定' })）").Trim()
    try {
        if ($name)  { Set-GitConfigValue -RootDir $RootDir -Name "user.name"  -Value $name }
        if ($email) { Set-GitConfigValue -RootDir $RootDir -Name "user.email" -Value $email }
        if ($name -or $email) { Write-Status -Level "OK" -Message "已更新預設提交者身分" }
    } catch {
        Write-Status -Level "ERR" -Message $_.Exception.Message
    }
    Wait-UserPause
}

function global:Invoke-GitCredentialRepair {
    param([string]$RootDir = $env:PORTABLE_DEV_ROOT)
    Show-Screen -Subtitle "修復認證設定" -RootDir $RootDir
    [void](Initialize-GitCredentialConfig -RootDir $RootDir -Force)
    $status = Get-GitCredentialStatus -RootDir $RootDir
    if ($status.Ok) { Write-Status -Level "OK" -Message "credential.helper：$($status.Text)" }
    else { Write-Status -Level "WARN" -Message "credential.helper：$($status.Text)（可能有 repo 或其他設定檔覆寫）" }
    Write-Host ""
    Write-Host "  若先前曾在 helper-selector 選過 wincred，主機的 Windows 認證管理員可能仍留有 git:https://github.com 的項目，" -ForegroundColor Gray
    Write-Host "  可從「控制台 > 認證管理員 > Windows 認證」手動刪除。" -ForegroundColor Gray
    Wait-UserPause
}
