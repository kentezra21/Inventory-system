<#
.SYNOPSIS
  Builds the POS and Inventory Android apps for shops: release builds,
  obfuscated, signed with your own key.

.DESCRIPTION
  Obfuscation renames the app's classes and functions, which makes taking it
  apart much harder. The symbol files needed to read crash reports are kept
  in installer\out\symbols\<app>-<version>; keep them with each release.

  The first time, run with -NewKey to create your signing key in
  %USERPROFILE%\.nkflow. Back that folder up somewhere safe: Android only
  installs updates signed with the same key.

  Low-stock push alerts need the Firebase project's google-services.json
  (docs/push-alerts.md): pass it with -FirebaseConfig, or keep it at
  %USERPROFILE%\.nkflow\google-services.json. Without it the Inventory app
  works as before, without alerts while it's closed.

.EXAMPLE
  .\installer\build-android.ps1 -NewKey
  .\installer\build-android.ps1 -Version 1.2.0 -BuildNumber 12
  .\installer\build-android.ps1 -Version 1.2.0 -BuildNumber 12 -FirebaseConfig $HOME\Downloads\google-services.json
#>
param(
    [string]$Version = '1.0.0',
    [int]$BuildNumber = 1,
    [switch]$NewKey,
    [string]$FirebaseConfig = ''
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path -Parent $here
$out = Join-Path $here 'out'
$apps = @(@{ Name = 'POS'; Dir = 'apps\pos_app' }, @{ Name = 'Inventory'; Dir = 'apps\inventory_app' })
$keyDir = Join-Path $env:USERPROFILE '.nkflow'
$keystore = Join-Path $keyDir 'android-release.jks'

function Step([string]$m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Run([string]$exe, [string[]]$arguments) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $exe @arguments | Out-Host
    $code = $LASTEXITCODE; $ErrorActionPreference = $old
    if ($code -ne 0) { throw "$exe failed ($code)" }
}

if ($NewKey) {
    if (Test-Path $keystore) { throw "$keystore already exists. Delete it only if no app was ever released with it." }
    $keytool = @("$env:JAVA_HOME\bin\keytool.exe", "$env:ProgramFiles\Android\Android Studio\jbr\bin\keytool.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $keytool) { throw 'keytool not found: install Android Studio or set JAVA_HOME.' }
    New-Item -ItemType Directory -Force -Path $keyDir | Out-Null
    $b = New-Object byte[] 18
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
    $password = -join ($b | ForEach-Object { $_.ToString('x2') })
    Step 'Creating the signing key'
    Run $keytool @('-genkeypair', '-v', '-keystore', $keystore, '-alias', 'nkflow', '-keyalg', 'RSA', '-keysize', '4096',
        '-validity', '10000', '-storepass', $password, '-keypass', $password, '-dname', 'CN=NK Flow, O=NK Flow, C=KE')
    $props = @("storeFile=$($keystore -replace '\\', '/')", "storePassword=$password", 'keyAlias=nkflow', "keyPassword=$password")
    Set-Content -Path (Join-Path $keyDir 'key.properties') -Value $props -Encoding ascii
    Write-Host "Key created in $keyDir. BACK THIS FOLDER UP: without it you can't update the apps on phones." -ForegroundColor Yellow
}

$keyProps = Join-Path $keyDir 'key.properties'
foreach ($app in $apps) {
    $target = Join-Path $root "$($app.Dir)\android\key.properties"
    if (Test-Path $keyProps) {
        Copy-Item $keyProps $target -Force
    } else {
        Write-Host "No signing key yet: $($app.Name) is signed with the debug key. Run with -NewKey for releases." -ForegroundColor Yellow
    }
}

# Push alerts: the Inventory app's Firebase settings, from google-services.json.
$firebase = @()
if (-not $FirebaseConfig) {
    $default = Join-Path $keyDir 'google-services.json'
    if (Test-Path $default) { $FirebaseConfig = $default }
}
if ($FirebaseConfig) {
    $gs = Get-Content $FirebaseConfig -Raw | ConvertFrom-Json
    $client = $gs.client | Where-Object { $_.client_info.android_client_info.package_name -eq 'com.nkflow.inventory' } |
        Select-Object -First 1
    if (-not $client) { throw "$FirebaseConfig has no Android app com.nkflow.inventory: add it in the Firebase console." }
    $firebase = @(
        "--dart-define=FIREBASE_API_KEY=$($client.api_key[0].current_key)",
        "--dart-define=FIREBASE_APP_ID=$($client.client_info.mobilesdk_app_id)",
        "--dart-define=FIREBASE_SENDER_ID=$($gs.project_info.project_number)",
        "--dart-define=FIREBASE_PROJECT_ID=$($gs.project_info.project_id)"
    )
    Write-Host "Push alerts: on (Firebase project $($gs.project_info.project_id))" -ForegroundColor Green
} else {
    Write-Host 'Push alerts: off (no google-services.json; see docs/push-alerts.md)' -ForegroundColor Yellow
}

New-Item -ItemType Directory -Force -Path $out | Out-Null
foreach ($app in $apps) {
    Step "Building NK Flow $($app.Name) $Version"
    $symbols = Join-Path $out "symbols\$($app.Name.ToLower())-$Version"
    Push-Location (Join-Path $root $app.Dir)
    try {
        # Phones only (ARM): leaving out the x86 code for emulators makes the APK much smaller to share.
        $flutterArgs = @('build', 'apk', '--release', '--obfuscate', "--split-debug-info=$symbols",
            '--target-platform=android-arm,android-arm64',
            "--build-name=$Version", "--build-number=$BuildNumber")
        if ($app.Name -eq 'Inventory') { $flutterArgs += $firebase }
        Run 'flutter' $flutterArgs
    } finally { Pop-Location }
    $apk = Join-Path $out "NKFlow-$($app.Name)-$Version.apk"
    Copy-Item (Join-Path $root "$($app.Dir)\build\app\outputs\flutter-apk\app-release.apk") $apk -Force
    Write-Host ("    {0} ({1:N0} MB)" -f $apk, ((Get-Item $apk).Length / 1MB)) -ForegroundColor Green
}
