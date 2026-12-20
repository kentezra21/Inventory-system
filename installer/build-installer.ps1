<#
.SYNOPSIS
  Builds NKFlowSetup-<version>.exe, the installer for a shop's computer.

.DESCRIPTION
  Puts together installer\out\payload:
    server\nkflow-server.exe   the shop server (Go), for 64-bit Windows
    web\pos, web\inventory       the POS and Inventory apps, served by the server
    apps\NK Flow POS.exe, apps\NK Flow Inventory.exe
                                 their windows, with their own taskbar icons
    pgsql\                       PostgreSQL (bin, lib, share only)
    cloudflared\cloudflared.exe   connects the shop to its remote address
    redist\vc_redist.x64.exe     the Visual C++ runtime PostgreSQL needs
    scripts\                     setup, backup and removal scripts
    icons\
  then compiles installer\nkflow.iss with Inno Setup.

  Release builds for shops pass -ControlUrl and -ControlPublicKey: they are
  built into the server, so it can't run without a sign-up code or be
  pointed at another control plane. Without them the build is for testing.

.EXAMPLE
  .\installer\build-installer.ps1 -Version 1.2.0 -ControlUrl https://console.nkflow.co.ke -ControlPublicKey <key>
#>
param(
    [string]$Version = '1.0.0',
    [string]$ControlUrl = '',
    [string]$ControlPublicKey = '',
    [string]$PostgresVersion = '17.11-2',
    [string]$CloudflaredVersion = '2026.5.0',
    [switch]$SkipApps,
    [string]$Iscc = ''
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path -Parent $here
$out = Join-Path $here 'out'
$payload = Join-Path $out 'payload'
$cache = Join-Path $here '.cache'

function Step([string]$m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Run([string]$exe, [string[]]$arguments) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $exe @arguments | Out-Host
    $code = $LASTEXITCODE; $ErrorActionPreference = $old
    if ($code -ne 0) { throw "$exe $($arguments -join ' ') failed ($code)" }
}

if ($ControlPublicKey -and -not $ControlUrl) { throw '-ControlPublicKey needs -ControlUrl.' }
if (-not $ControlPublicKey) {
    Write-Host 'Note: no -ControlPublicKey, so this is a TEST build: the control plane is not built in.' -ForegroundColor Yellow
}

Step 'Preparing the payload folder'
if (Test-Path $payload) { Remove-Item $payload -Recurse -Force }
New-Item -ItemType Directory -Force -Path $payload, $cache | Out-Null

# Server ---------------------------------------------------------------------
Step 'Building the shop server'
$pkg = 'github.com/kentezra21/inventory-system/backend/internal/config'
$ldflags = "-s -w -X $pkg.buildVersion=$Version -X $pkg.buildControlURL=$(if ($ControlPublicKey) { $ControlUrl }) -X $pkg.buildControlPublicKey=$ControlPublicKey"
$env:GOOS = 'windows'; $env:GOARCH = 'amd64'; $env:CGO_ENABLED = '0'
Push-Location (Join-Path $root 'backend')
try {
    Run 'go' @('build', '-trimpath', "-ldflags=$ldflags", '-o', (Join-Path $payload 'server\nkflow-server.exe'), './cmd/api')
} finally {
    Pop-Location
    Remove-Item Env:\GOOS, Env:\GOARCH, Env:\CGO_ENABLED
}

# Apps -----------------------------------------------------------------------
foreach ($app in @(@{ Name = 'pos'; Dir = 'apps\pos_app' }, @{ Name = 'inventory'; Dir = 'apps\inventory_app' })) {
    $built = Join-Path $root "$($app.Dir)\build\web-shop"
    if (-not $SkipApps -or -not (Test-Path $built)) {
        Step "Building the $($app.Name) app"
        Push-Location (Join-Path $root $app.Dir)
        try {
            Run 'flutter' @('build', 'web', '--release', '--no-web-resources-cdn', '--base-href', "/$($app.Name)/",
                '--dart-define=SERVED_BY_SHOP=true', "--dart-define=APP_VERSION=$Version", '--output', 'build\web-shop')
        } finally { Pop-Location }
    }
    Copy-Item $built (Join-Path $payload "web\$($app.Name)") -Recurse
    New-Item -ItemType Directory -Force -Path (Join-Path $payload 'icons') | Out-Null
    Copy-Item (Join-Path $root "$($app.Dir)\windows\runner\resources\app_icon.ico") (Join-Path $payload "icons\$($app.Name).ico")
}

# App launchers ----------------------------------------------------------------
# Small programs that open each app in its own window with its own icon, so
# the taskbar shows and pins NK Flow rather than the browser.
$launcher = Join-Path $here 'launcher'
$syso = Join-Path $launcher 'rsrc_windows_amd64.syso'
Push-Location $launcher
$env:GOOS = 'windows'; $env:GOARCH = 'amd64'; $env:CGO_ENABLED = '0'
try {
    foreach ($app in @(@{ Path = 'pos'; Name = 'NK Flow POS' }, @{ Path = 'inventory'; Name = 'NK Flow Inventory' })) {
        Step "Building the $($app.Name) launcher"
        Run 'go' @('run', './mkres', '-ico', (Join-Path $payload "icons\$($app.Path).ico"), '-name', $app.Name,
            '-version', $Version, '-out', $syso)
        Run 'go' @('build', '-trimpath', "-ldflags=-s -w -H windowsgui -X main.appPath=$($app.Path)",
            '-o', (Join-Path $payload "apps\$($app.Name).exe"), '.')
    }
} finally {
    Remove-Item $syso -ErrorAction SilentlyContinue
    Pop-Location
    Remove-Item Env:\GOOS, Env:\GOARCH, Env:\CGO_ENABLED
}

# cloudflared ----------------------------------------------------------------
# Connects the shop's server out to Cloudflare, for its remote address
# (backend/internal/remote). Only a copy signed by Cloudflare is used.
$cloudflared = Join-Path $cache "cloudflared-$CloudflaredVersion.exe"
if (-not (Test-Path $cloudflared)) {
    Step "Downloading cloudflared $CloudflaredVersion (about 50 MB, once)"
    $url = "https://github.com/cloudflare/cloudflared/releases/download/$CloudflaredVersion/cloudflared-windows-amd64.exe"
    Run 'curl.exe' @('-fL', '-o', "$cloudflared.part", $url)
    Move-Item "$cloudflared.part" $cloudflared
}
$signature = Get-AuthenticodeSignature $cloudflared
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(^|, )O="?Cloudflare, Inc\.') {
    Remove-Item $cloudflared
    throw "cloudflared isn't signed by Cloudflare ($($signature.Status)); deleted it. Run the build again."
}
Step 'Adding cloudflared'
New-Item -ItemType Directory -Force -Path (Join-Path $payload 'cloudflared') | Out-Null
Copy-Item $cloudflared (Join-Path $payload 'cloudflared\cloudflared.exe')

# PostgreSQL -----------------------------------------------------------------
$zip = Join-Path $cache "postgresql-$PostgresVersion-windows-x64-binaries.zip"
if (-not (Test-Path $zip)) {
    Step "Downloading PostgreSQL $PostgresVersion (about 330 MB, once)"
    $url = "https://get.enterprisedb.com/postgresql/postgresql-$PostgresVersion-windows-x64-binaries.zip"
    Run 'curl.exe' @('-fL', '-o', "$zip.part", $url)
    Move-Item "$zip.part" $zip
}
Step 'Adding PostgreSQL (server files only)'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($zip)
try {
    foreach ($entry in $archive.Entries) {
        # pgsql/bin, lib and share; not pgAdmin, StackBuilder, headers, docs or symbols.
        if ($entry.FullName -notmatch '^pgsql/(bin|lib|share)/' -or $entry.Name -eq '') { continue }
        if ($entry.FullName -match '\.(pdb|lib)$' -and $entry.FullName -match '^pgsql/lib/') { continue }
        $dest = Join-Path $payload ($entry.FullName -replace '/', '\')
        New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $true)
    }
} finally { $archive.Dispose() }
foreach ($tool in @('initdb.exe', 'pg_ctl.exe', 'postgres.exe', 'pg_dump.exe', 'pg_restore.exe', 'createdb.exe', 'pg_isready.exe')) {
    if (-not (Test-Path (Join-Path $payload "pgsql\bin\$tool"))) { throw "PostgreSQL is missing $tool" }
}

# PostgreSQL needs the Visual C++ runtime (vcruntime140.dll, msvcp140.dll),
# which a fresh Windows often lacks: setup installs it when it's missing.
$redist = Join-Path $cache 'vc_redist.x64.exe'
if (-not (Test-Path $redist)) {
    Step 'Downloading the Visual C++ runtime (about 25 MB, once)'
    Run 'curl.exe' @('-fL', '-o', "$redist.part", 'https://aka.ms/vs/17/release/vc_redist.x64.exe')
    Move-Item "$redist.part" $redist
}
New-Item -ItemType Directory -Force -Path (Join-Path $payload 'redist') | Out-Null
Copy-Item $redist (Join-Path $payload 'redist\vc_redist.x64.exe')

# Scripts --------------------------------------------------------------------
Step 'Adding the setup scripts'
Copy-Item (Join-Path $here 'files') (Join-Path $payload 'scripts') -Recurse
Set-Content -Path (Join-Path $payload 'VERSION.txt') -Value "NK Flow $Version" -Encoding ascii

$size = (Get-ChildItem $payload -Recurse -File | Measure-Object Length -Sum).Sum / 1MB
Write-Host ("    payload: {0:N0} MB" -f $size)

# Installer ------------------------------------------------------------------
if (-not $Iscc) {
    $Iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $Iscc) { throw 'Inno Setup is not installed: winget install JRSoftware.InnoSetup' }
Step 'Compiling the installer'
$isccArgs = @("/DAppVersion=$Version", '/Q')
if ($ControlUrl -and -not $ControlPublicKey) { $isccArgs += "/DControlUrl=$ControlUrl" }
Run $Iscc ($isccArgs + (Join-Path $here 'nkflow.iss'))
$exe = Join-Path $out "NKFlowSetup-$Version.exe"
Write-Host ''
Write-Host ("Built {0} ({1:N0} MB)" -f $exe, ((Get-Item $exe).Length / 1MB)) -ForegroundColor Green
