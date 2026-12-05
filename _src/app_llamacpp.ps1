param([string]$RootDir = $env:PORTABLE_DEV_ROOT, [string]$ToolKey = "llamacpp", [string]$Mode = "install")
$ErrorActionPreference = "Stop"

$meta = Get-ToolMeta -RootDir $RootDir -ToolKey $ToolKey
$repo = "ggml-org/llama.cpp"

# llama.cpp 的「Latest」發行已改為 ggml 函式庫版本（如 v1.1.1，僅含 nightly-tag.txt），
# 實際的預編譯版本（bNNNN）被標為 prerelease，因此不能使用 /releases/latest，需自行找出最新的 bNNNN 標籤
function Get-LlamaCppBuildTags {
    $tags = New-Object System.Collections.Generic.List[string]

    # 優先解析發行 Atom feed（包含 prerelease，不耗用 API 額度）
    try {
        $feed = (Invoke-WebRequest -Uri "https://github.com/$repo/releases.atom" -UseBasicParsing -TimeoutSec 30).Content
        foreach ($m in [regex]::Matches($feed, '/releases/tag/(b\d+)"')) {
            $t = $m.Groups[1].Value
            if (-not $tags.Contains($t)) { $tags.Add($t) }
        }
    } catch {}

    # 後備：GitHub REST API
    if ($tags.Count -eq 0) {
        $headers = @{ "User-Agent" = "PortableDEV-Installer"; "Accept" = "application/vnd.github+json" }
        if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
            $headers["Authorization"] = "Bearer $($env:GITHUB_TOKEN)"
        }
        $rels = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases?per_page=30" -Headers $headers -TimeoutSec 20
        foreach ($r in @($rels)) {
            $t = [string]$r.tag_name
            if ($t -match '^b\d+$' -and -not $r.draft -and -not $tags.Contains($t)) { $tags.Add($t) }
        }
    }

    if ($tags.Count -eq 0) { throw "無法從 GitHub 取得 $repo 的最新建置版本資訊" }
    return @($tags | Sort-Object { [int]$_.Substring(1) } -Descending)
}

$buildTags = @(Get-LlamaCppBuildTags)
$latestTag = [string]$buildTags[0]
if ($Mode -eq "query") { return @{ Version = $latestTag; Url = "https://github.com/$repo/releases/tag/$latestTag" } }

if ((Get-SystemArch) -eq "arm64") {
    throw "llama.cpp 後端目前僅提供 Windows x64（CUDA / Vulkan）版本，ARM64 裝置不支援。"
}

# ==============================================================================
# 後端變體定義（CUDA 12 / CUDA 13 / Vulkan）
# ==============================================================================

$variantDefs = @(
    @{ Key = "cuda12"; Order = 1; Short = "CUDA 12"; CudaMajor = 12; Label = "CUDA 12 後端"
       Desc = "Windows x64 (CUDA 12)：NVIDIA 顯卡，驅動需支援 CUDA 12.x；自動合併 cudart 執行庫" }
    @{ Key = "cuda13"; Order = 2; Short = "CUDA 13"; CudaMajor = 13; Label = "CUDA 13 後端"
       Desc = "Windows x64 (CUDA 13)：較新的 NVIDIA 驅動（支援 CUDA 13.x）；自動合併 cudart 執行庫" }
    @{ Key = "vulkan"; Order = 3; Short = "Vulkan"; CudaMajor = 0; Label = "Vulkan 後端"
       Desc = "Windows x64 (Vulkan)：通用 AMD / Intel / NVIDIA 顯卡，不確定顯卡型號時的安全選擇" }
)

function Get-LlamaCppAssetNames {
    param([string]$Tag)
    $names = New-Object System.Collections.Generic.List[string]

    # 優先解析 GitHub 發行頁的資產清單（不耗用 API 額度）
    try {
        $html = (Invoke-WebRequest -Uri "https://github.com/$repo/releases/expanded_assets/$Tag" -UseBasicParsing -TimeoutSec 30).Content
        foreach ($m in [regex]::Matches($html, '/releases/download/[^/"]+/([^"/?]+\.zip)')) {
            $n = [System.Uri]::UnescapeDataString($m.Groups[1].Value)
            if (-not $names.Contains($n)) { $names.Add($n) }
        }
    } catch {}

    # 後備：GitHub REST API
    if ($names.Count -eq 0) {
        $headers = @{ "User-Agent" = "PortableDEV-Installer"; "Accept" = "application/vnd.github+json" }
        if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_TOKEN)) {
            $headers["Authorization"] = "Bearer $($env:GITHUB_TOKEN)"
        }
        $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases/tags/$Tag" -Headers $headers -TimeoutSec 20
        foreach ($a in @($rel.assets)) {
            if ([string]$a.name -like "*.zip") { $names.Add([string]$a.name) }
        }
    }
    return @($names)
}

function Resolve-LlamaAssets {
    param(
        [hashtable]$Def,
        [string[]]$AssetNames,
        [string]$Tag
    )

    if ($Def.CudaMajor -gt 0) {
        # CUDA 小版號會隨發行更動（如 12.4 / 13.1 / 13.3），取同大版號中最新者，且 cudart 必須與主程式同一版本
        $rx    = "^llama-.+-bin-win-cuda-$($Def.CudaMajor)\.(\d+)-x64\.zip$"
        $cands = @($AssetNames | Where-Object { $_ -match $rx } | Sort-Object { [int]([regex]::Match($_, $rx).Groups[1].Value) } -Descending)
        if ($cands.Count -eq 0) {
            throw "此版本 ($Tag) 的發行檔中找不到 CUDA $($Def.CudaMajor) 後端，請改選其他後端或稍後再試。"
        }
        $main    = [string]$cands[0]
        $cudaVer = "$($Def.CudaMajor)." + [regex]::Match($main, $rx).Groups[1].Value
        $rt      = "cudart-llama-bin-win-cuda-$cudaVer-x64.zip"
        if ($AssetNames -notcontains $rt) {
            throw "找不到與 $main 對應的 CUDA 執行庫 ($rt)。"
        }
        return @{ Main = $main; Runtime = $rt; Detail = "CUDA $cudaVer" }
    }

    $vk = @($AssetNames | Where-Object { $_ -match '^llama-.+-bin-win-vulkan-x64\.zip$' })
    if ($vk.Count -eq 0) {
        throw "此版本 ($Tag) 的發行檔中找不到 Vulkan 後端，請改選其他後端或稍後再試。"
    }
    return @{ Main = [string]$vk[0]; Runtime = ""; Detail = "Vulkan" }
}

# ==============================================================================
# 安裝前狀態與後端選擇
# ==============================================================================

$installed        = Test-ToolInstalled -RootDir $RootDir -ToolKey $ToolKey
$installedVer     = if ($installed) { Get-InstalledToolVersion -RootDir $RootDir -ToolKey $ToolKey } else { $null }
$installedVariant = if ($installed) { Get-InstalledToolVariant -RootDir $RootDir -ToolKey $ToolKey } else { $null }
$installedShort   = ($variantDefs | Where-Object { $_.Key -eq $installedVariant } | ForEach-Object { $_.Short } | Select-Object -First 1)

# 已安裝的後端排在第一位，直接按 Enter 即為「維持原後端更新」
$orderedDefs = @($variantDefs | Sort-Object { if ($_.Key -eq $installedVariant) { 0 } else { 1 } }, { $_.Order })

$pick      = @{ Key = $null }
$menuItems = @()
$numKey    = 0
foreach ($d in $orderedDefs) {
    $numKey++
    $dk       = [string]$d.Key
    $descText = [string]$d.Desc
    if ($dk -eq $installedVariant) { $descText += "（目前已安裝）" }
    $menuItems += @{
        Key     = "$numKey"
        Label   = [string]$d.Label
        Desc    = $descText
        Action  = { $pick.Key = $dk; return "EXIT" }.GetNewClosure()
        NoPause = $true
    }
}
$menuFooter = @(
    @{ Key = "0"; Label = "取消"; Desc = "取消安裝 llama.cpp"; Action = { return "RETURN" }; NoPause = $true }
)

Invoke-InteractiveMenu `
    -SelectionMode "Single" `
    -Subtitle "安裝 llama.cpp - 選擇運算後端" `
    -Items $menuItems `
    -ActionButtons $menuFooter `
    -RootDir $RootDir `
    -RenderHeaderExtra {
        Write-Host "  最新版本：$latestTag" -ForegroundColor Cyan
        if ($installed) {
            $curText = if ($installedVariant) { "$installedVer [$installedShort]" } else { "$installedVer（未記錄後端）" }
            Write-Host "  目前安裝：$curText" -ForegroundColor Cyan
        }
        Write-Host "  選擇原則：NVIDIA 顯卡優先 CUDA（依驅動版本選 12 或 13）；AMD / Intel 或不確定時請選 Vulkan" -ForegroundColor DarkGray
    }

if (-not $pick.Key) {
    Write-Status -Level "SKIP" -Message "已取消 $($meta.Name) 安裝。"
    return
}

$def = $variantDefs | Where-Object { $_.Key -eq $pick.Key } | Select-Object -First 1

# 最新建置的 Windows 發行檔可能仍在上傳中，找不到所需後端時往前回溯數個建置
$plan    = $null
$lastErr = $null
foreach ($tag in @($buildTags | Select-Object -First 5)) {
    Write-Status -Level "INFO" -Message "正在取得 llama.cpp $tag 發行檔清單..."
    try {
        $assetNames = @(Get-LlamaCppAssetNames -Tag $tag)
        $plan = Resolve-LlamaAssets -Def $def -AssetNames $assetNames -Tag $tag
        if ($tag -ne $latestTag) {
            Write-Status -Level "WARN" -Message "最新建置 $latestTag 尚未提供 $($def.Short) 發行檔，改用 $tag。"
            $latestTag = $tag
        }
        break
    } catch {
        $lastErr = $_
    }
}
if ($null -eq $plan) { throw $lastErr }
Write-Status -Level "INFO" -Message "選定後端：$($plan.Detail)（$($plan.Main)）"

# ==============================================================================
# 防止混裝不同版本 / 不同運算後端
# ==============================================================================

if ($installed -and $installedVariant -and ($installedVariant -ne $def.Key)) {
    # 切換硬體後端：禁止直接覆蓋，以免 CUDA / Vulkan DLL 互相衝突
    $sw = @{ Go = $false }
    $swItems = @(
        @{
            Key     = "1"
            Label   = "清除舊版後重裝"
            Desc    = "先停止背景服務並徹底清除 apps\$($meta.Dir) 內的 $installedShort 後端，再安裝 $($def.Short)（Models 內的模型與設定不受影響）"
            Action  = { $sw.Go = $true; return "EXIT" }.GetNewClosure()
            NoPause = $true
        }
    )
    $swFooter = @(
        @{ Key = "0"; Label = "取消操作"; Desc = "保留目前的 $installedShort 後端，不做任何變更"; Action = { return "RETURN" }; NoPause = $true }
    )
    Invoke-InteractiveMenu `
        -SelectionMode "Single" `
        -Subtitle "切換 llama.cpp 運算後端" `
        -Items $swItems `
        -ActionButtons $swFooter `
        -RootDir $RootDir `
        -RenderHeaderExtra {
            Write-Host "  目前已安裝：$installedVer [$installedShort]" -ForegroundColor Cyan
            Write-Host "  欲切換為　：$latestTag [$($def.Short)]" -ForegroundColor Cyan
            Write-Host "  為避免不同運算後端的 DLL 互相衝突，不允許直接覆蓋安裝，請選擇處理方式：" -ForegroundColor Yellow
        }
    if (-not $sw.Go) {
        Write-Status -Level "SKIP" -Message "已取消切換後端，維持目前的 $installedShort 安裝。"
        return
    }
} elseif ($installed -and $installedVariant -and ($installedVariant -eq $def.Key)) {
    # 同後端：僅詢問是否更新至最新版本
    if ($installedVer -eq $latestTag) {
        Write-Status -Level "SKIP" -Message "$($meta.Name) [$($def.Short)] 已是最新版本 ($latestTag)，跳過下載。"
        return
    }
    $prompt = "目前 $installedVer [$($def.Short)]，最新為 $latestTag，是否更新（維持 $($def.Short) 後端）？"
    if (-not (Confirm-CursorYesNo -Prompt $prompt -DefaultYes $true)) {
        Write-Status -Level "SKIP" -Message "已略過 $($meta.Name) 更新。"
        return
    }
}

# ==============================================================================
# 下載、合併解壓縮與登錄
# ==============================================================================

# 覆蓋或清除前務必先停止背景推論服務，解除 DLL 與 .gguf 檔案鎖定
if (Get-Command "Stop-LlamaServerBackground" -ErrorAction SilentlyContinue) {
    $stoppedCount = Stop-LlamaServerBackground -RootDir $RootDir -Quiet
    if ($stoppedCount -gt 0) {
        Write-Status -Level "INFO" -Message "已先停止運行中的 llama-server 背景服務。"
    }
}

$appsDir  = Join-Path $RootDir "apps"
$mainFile = Invoke-ResumableDownload `
    -Url "https://github.com/$repo/releases/download/$latestTag/$($plan.Main)" `
    -DestinationDir $appsDir `
    -FileName $plan.Main `
    -DisplayName "llama.cpp $latestTag ($($def.Short))" `
    -KeepInCache

$rtFile = ""
if (-not [string]::IsNullOrWhiteSpace($plan.Runtime)) {
    $rtFile = Invoke-ResumableDownload `
        -Url "https://github.com/$repo/releases/download/$latestTag/$($plan.Runtime)" `
        -DestinationDir $appsDir `
        -FileName "$latestTag-$($plan.Runtime)" `
        -DisplayName "CUDA 執行庫 ($($plan.Detail))" `
        -KeepInCache
}

$targetDir = Join-Path $RootDir "apps\$($meta.Dir)"
$tmpDir    = Join-Path $RootDir "apps\_cache\tmp_$($meta.Dir)_$(Get-Random)"

try {
    Write-Status -Level "INFO" -Message "正在解壓縮 llama.cpp 主程式..."
    Expand-PortableArchive -ArchivePath $mainFile -DestinationDir $tmpDir -RootDir $RootDir

    $serverExe = Get-ChildItem -LiteralPath $tmpDir -Filter "llama-server.exe" -Recurse -File | Select-Object -First 1
    if ($null -eq $serverExe) {
        throw "在壓縮檔中找不到 llama-server.exe（壓縮檔可能損毀，請清理快取後重試）。"
    }

    # 通過所有檢查後才清除舊版，避免下載或解壓失敗時毀損既有安裝
    Clear-ToolDirectory -TargetDir $targetDir
    Remove-InstalledToolRecord -RootDir $RootDir -ToolKey $ToolKey
    New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    Copy-Item -Path (Join-Path $serverExe.DirectoryName "*") -Destination $targetDir -Recurse -Force

    if (-not [string]::IsNullOrWhiteSpace($rtFile)) {
        Write-Status -Level "INFO" -Message "正在合併 CUDA 執行庫 DLL..."
        Expand-PortableArchive -ArchivePath $rtFile -DestinationDir $targetDir -RootDir $RootDir
    }

    Get-ChildItem -LiteralPath $targetDir -Recurse -File -Include "*.exe", "*.dll" -ErrorAction SilentlyContinue |
        ForEach-Object { Unblock-File -LiteralPath $_.FullName -ErrorAction SilentlyContinue }
} finally {
    if (Test-Path -LiteralPath $tmpDir) {
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Complete-ToolInstall -RootDir $RootDir -ToolKey $ToolKey -Version $latestTag -Variant $def.Key
Write-Status -Level "INFO" -Message "請至主選單 [M] 本地端 AI 管理中心 下載模型並啟用，再以 [L] 啟動推論服務。"
