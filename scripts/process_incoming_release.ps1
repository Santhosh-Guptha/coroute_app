# Automated Pipeline: Ingest incoming release zip, resolve, build and publish to Play Store
param (
    [string]$ZipPath
)

$ErrorActionPreference = "Stop"

if (-not $ZipPath) {
    Write-Host "[*] Searching for new release zip..." -ForegroundColor Cyan
    $nodeScript = "$PSScriptRoot\check_incoming_release.js"
    $check = & node $nodeScript
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[-] No new release zip file detected in Downloads, _incoming, or workspace." -ForegroundColor Yellow
        exit 1
    }
    # Parse path from output
    $ZipPath = ($check | Select-String -Pattern "New release zip found:\s*(.*?)\s*\(").Matches[0].Groups[1].Value
}

if (-not (Test-Path $ZipPath)) {
    Write-Error "Release zip not found at: $ZipPath"
    exit 1
}

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " Processing Incoming Release: $ZipPath                    " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$extractDir = "$PSScriptRoot\..\scratch\incoming_release"
if (Test-Path $extractDir) {
    Remove-Item $extractDir -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $extractDir | Out-Null

Write-Host "[*] Extracting archive..." -ForegroundColor Yellow
tar -xf "$ZipPath" -C "$extractDir"

Write-Host "[*] Merging updates into coroute_app..." -ForegroundColor Yellow
$corouteApp = Resolve-Path "$PSScriptRoot\..\coroute_app"

Get-ChildItem -Path $extractDir -Recurse -File | ForEach-Object {
    $relPath = Resolve-Path -Relative -BasePath $extractDir $_.FullName
    $destPath = Join-Path $corouteApp $relPath
    $destDir = Split-Path $destPath
    if (-not (Test-Path $destDir)) {
        New-Item -ItemType Directory -Force -Path $destDir | Out-Null
    }
    Copy-Item $_.FullName $destPath -Force
    Write-Host "  Updated: $relPath" -ForegroundColor Green
}

Write-Host "[*] Running static analysis..." -ForegroundColor Yellow
Push-Location $corouteApp
try {
    flutter analyze
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[!] Static analysis reported warnings/errors. Reviewing..." -ForegroundColor Yellow
    }

    Write-Host "[*] Running unit and widget test suite..." -ForegroundColor Yellow
    flutter test
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Tests failed! Aborting release build."
        exit 1
    }

    Write-Host "[*] Building production release App Bundle (.aab)..." -ForegroundColor Yellow
    flutter build appbundle --release --obfuscate --split-debug-info=build/symbols
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Failed to build App Bundle."
        exit 1
    }
} finally {
    Pop-Location
}

Write-Host "[*] Publishing to Google Play Console..." -ForegroundColor Yellow
& "$PSScriptRoot\publish_play.ps1"

Write-Host "`n==========================================================" -ForegroundColor Green
Write-Host " Release successfully processed, built and published!     " -ForegroundColor Green
Write-Host "==========================================================" -ForegroundColor Green
