# 1-Click Google Play Store Automated Publisher
param (
    [string]$Key = "C:\Users\santhosh\Downloads\corout-uat-f02d3c1751f4.json",
    [string[]]$Tracks = @("internal", "alpha", "Groups"),
    [string]$Aab = ""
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

$extraArgs = @()
if ($Aab -ne "") {
    $extraArgs += @("--aab", $Aab)
}

$cmdArgs = @("$scriptPath", "--key", $Key, "--tracks") + $Tracks + $extraArgs
& "$venvPython" @cmdArgs
