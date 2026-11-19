# Quick-upload release binary to Firebase App Distribution Console
param (
    [string]$ApkPath = "$PSScriptRoot\..\coroute_app\release\v3.57.0\coroute-v3.57.0-universal.apk",
    [string]$AppId = "1:87798956679:android:3c80773227ff3cee24ee22",
    [string]$Project = "corout-uat",
    [string]$Notes = "CoRoute v3.57.0 (Build 10037) Production Release - Planned Trips, Profiles Everywhere & Push Catalogue"
)

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " Uploading APK to Firebase App Distribution Console...    " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

if (-not (Test-Path $ApkPath)) {
    Write-Host "APK not found at $ApkPath! Falling back to build output..." -ForegroundColor Yellow
    $ApkPath = "$PSScriptRoot\..\coroute_app\build\app\outputs\flutter-apk\app-release.apk"
}

if (-not (Test-Path $ApkPath)) {
    Write-Error "Release APK not found! Please build it first."
    exit 1
}

$resolvedApk = (Resolve-Path $ApkPath).Path
Write-Host "Selected Binary: $resolvedApk" -ForegroundColor Green
Write-Host "Target App ID:   $AppId" -ForegroundColor Green
Write-Host "Firebase Project:$Project" -ForegroundColor Green

& firebase appdistribution:distribute "$resolvedApk" `
    --app "$AppId" `
    --project "$Project" `
    --release-notes "$Notes"

if ($LASTEXITCODE -eq 0) {
    Write-Host "`nSuccessfully uploaded release binary to Firebase Console!" -ForegroundColor Green
    Write-Host "Console link: https://console.firebase.google.com/project/$Project/appdistribution" -ForegroundColor Cyan
} else {
    Write-Host "`nUpload failed with exit code $LASTEXITCODE" -ForegroundColor Red
}
