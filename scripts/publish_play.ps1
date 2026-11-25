# 1-Click Google Play Store Automated Publisher
param (
    [string]$Key = "C:\Users\santhosh\Downloads\corout-uat-f02d3c1751f4.json",
    [string[]]$Tracks = @("internal", "alpha", "Groups"),
    [string]$Aab = "",
    [string]$VersionName = "3.57.3",
    [string]$ReleaseNotes = "CoRoute v3.57.3: Field reliability fixes from 21-Nov group ride, intelligent group stop detection, cross-node push deduplication, smoothed speed display, adaptive intercom jitter buffer, and redesigned split expenses."
)

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " Publishing to Google Play Console (Automated API)        " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

if (-not (Test-Path $Key)) {
    Write-Error "Service account key not found at: $Key"
    exit 1
}

$venvPython = "$PSScriptRoot\..\.venv\Scripts\python.exe"
$scriptPath = "$PSScriptRoot\publish_play_console.py"

$extraArgs = @("--version-name", $VersionName, "--release-notes", $ReleaseNotes)
if ($Aab -ne "") {
    $extraArgs += @("--aab", $Aab)
}

$cmdArgs = @("$scriptPath", "--key", $Key, "--tracks") + $Tracks + $extraArgs
& "$venvPython" @cmdArgs
