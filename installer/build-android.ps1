<#
.SYNOPSIS
  Builds the POS and Inventory Android apps for shops: release builds,
  obfuscated, signed with your own key.

.DESCRIPTION
  Obfuscation renames the app's classes and functions, which makes taking it
  apart much harder. The symbol files needed to read crash reports are kept
  in installer\out\symbols\<app>-<version>; keep them with each release.

  The first time, run with -NewKey to create your signing key in
  %USERPROFILE%\.dukaflow. Back that folder up somewhere safe: Android only
  installs updates signed with the same key.

.EXAMPLE
  .\installer\build-android.ps1 -NewKey
  .\installer\build-android.ps1 -Version 1.2.0 -BuildNumber 12
#>
param(
    [string]$Version = '1.0.0',
    [int]$BuildNumber = 1,
    [switch]$NewKey
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path -Parent $here
$out = Join-Path $here 'out'
$apps = @(@{ Name = 'POS'; Dir = 'apps\pos_app' }, @{ Name = 'Inventory'; Dir = 'apps\inventory_app' })
$keyDir = Join-Path $env:USERPROFILE '.dukaflow'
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
    Run $keytool @('-genkeypair', '-v', '-keystore', $keystore, '-alias', 'dukaflow', '-keyalg', 'RSA', '-keysize', '4096',
        '-validity', '10000', '-storepass', $password, '-keypass', $password, '-dname', 'CN=Dukaflow, O=Dukaflow, C=KE')
    $props = @("storeFile=$($keystore -replace '\\', '/')", "storePassword=$password", 'keyAlias=dukaflow', "keyPassword=$password")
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

New-Item -ItemType Directory -Force -Path $out | Out-Null
foreach ($app in $apps) {
    Step "Building Dukaflow $($app.Name) $Version"
    $symbols = Join-Path $out "symbols\$($app.Name.ToLower())-$Version"
    Push-Location (Join-Path $root $app.Dir)
    try {
        # Phones only (ARM): leaving out the x86 code for emulators makes the APK much smaller to share.
        Run 'flutter' @('build', 'apk', '--release', '--obfuscate', "--split-debug-info=$symbols",
            '--target-platform=android-arm,android-arm64',
            "--build-name=$Version", "--build-number=$BuildNumber")
    } finally { Pop-Location }
    $apk = Join-Path $out "Dukaflow-$($app.Name)-$Version.apk"
    Copy-Item (Join-Path $root "$($app.Dir)\build\app\outputs\flutter-apk\app-release.apk") $apk -Force
    Write-Host ("    {0} ({1:N0} MB)" -f $apk, ((Get-Item $apk).Length / 1MB)) -ForegroundColor Green
}
