$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
$srcDir  = $PSScriptRoot

Import-Module (Join-Path $srcDir "ui_core.psm1") -Force
Import-Module (Join-Path $srcDir "sys_core.psm1") -Force

$verTag     = (Get-AppConfig -RootDir $RootDir).AppVer
$outputFile = "PortableDEV_${verTag}.txt"
$outputPath = Join-Path $RootDir $outputFile

$excludeDirs = @("apps", "data", "workspace", ".git", ".github")
$includeExts = @(".bat", ".ps1", ".psm1", ".psd1", ".md")

function Get-ProjectFiles ([string]$Dir) {
    foreach ($item in (Get-ChildItem -LiteralPath $Dir -Force -ErrorAction SilentlyContinue)) {
        if ($item.PSIsContainer) {
            if ($item.Name -notin $excludeDirs) { Get-ProjectFiles $item.FullName }
        } elseif (($item.Extension -in $includeExts) -and ($item.Name -notlike "PortableDEV_*") -and ($item.Name -notlike "dev_*")) {
            $item
        }
    }
}

$targetFiles = @(Get-ProjectFiles $RootDir | Sort-Object FullName)

function Get-TreeLines ([string]$CurrentPath, [string]$Prefix = "") {
    $items = @(Get-ChildItem -LiteralPath $CurrentPath -Force | Where-Object {
        $curr = $_
        if ($curr.PSIsContainer) {
            if ($curr.Name -in $excludeDirs) { return $false }
            $dirPrefix = $curr.FullName + "\"
            return ($targetFiles | Where-Object { $_.FullName.StartsWith($dirPrefix) }).Count -gt 0
        } else {
            return $targetFiles.FullName -contains $curr.FullName
        }
    } | Sort-Object { -not $_.PSIsContainer }, Name)

    for ($i = 0; $i -lt $items.Count; $i++) {
        $isLast    = ($i -eq ($items.Count - 1))
        $connector = if ($isLast) { "└── " } else { "├── " }
        "$Prefix$connector$($items[$i].Name)"
        if ($items[$i].PSIsContainer) {
            Get-TreeLines $items[$i].FullName ($Prefix + $(if ($isLast) { "    " } else { "│   " }))
        }
    }
}

$lines = @(
    "=== PROJECT DIRECTORY TREE ==="
    (Split-Path $RootDir -Leaf)
    Get-TreeLines $RootDir
    ""
    "=== SOURCE CODE DUMP ==="
    foreach ($file in $targetFiles) {
        "=== $($file.FullName.Substring($RootDir.Length + 1)) ==="
        Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
        ""
    }
)

[System.IO.File]::WriteAllLines($outputPath, $lines, (New-Object System.Text.UTF8Encoding $false))
Write-Status -Level "OK" -Message "匯出完成：$outputFile"