# Fast helper to open Google Play Console and reveal release files for instant drag & drop
param (
    [switch]$InternalAppSharing,
    [switch]$UniversalApk
)

$bundlePath = Resolve-Path "$PSScriptRoot\..\coroute_app\release\v3.56.0\coroute-v3.56.0.aab"
$apkPath    = Resolve-Path "$PSScriptRoot\..\coroute_app\release\v3.56.0\coroute-v3.56.0-universal.apk"
$symbolsDir = Resolve-Path "$PSScriptRoot\..\coroute_app\build\symbols"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " Google Play Console Release Launcher                     " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

if ($InternalAppSharing -or $UniversalApk) {
    Write-Host "Selected Mode: Internal App Sharing (Accepts APK or AAB)" -ForegroundColor Green
    $targetFile = $apkPath
    $targetUrl = "https://play.google.com/console/u/0/developers"
} else {
    Write-Host "Selected Mode: Standard Track Release (Requires AAB)" -ForegroundColor Green
    $targetFile = $bundlePath
    $targetUrl = "https://play.google.com/console"
}

Write-Host "Opening Google Play Console in browser..." -ForegroundColor Yellow
Start-Process $targetUrl

Write-Host "Revealing file in Windows Explorer..." -ForegroundColor Yellow
Start-Process explorer.exe "/select,`"$targetFile`""

Write-Host "`nInstructions:" -ForegroundColor Cyan
Write-Host "1. In Google Play Console, open your app ('CoRoute')."
Write-Host "2. Navigate to 'Testing' -> 'Internal testing' (or 'Release' -> 'Production')."
Write-Host "3. Click 'Create new release'."
Write-Host "4. Drag and drop the highlighted file into the upload box:" -ForegroundColor Green
Write-Host "   $targetFile" -ForegroundColor White
Write-Host "5. De-obfuscation symbols are located at:" -ForegroundColor Green
Write-Host "   $symbolsDir" -ForegroundColor White
Write-Host "==========================================================" -ForegroundColor Cyan
