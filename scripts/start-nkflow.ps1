<#
.SYNOPSIS
  Starts everything NK Flow needs on this PC and opens the apps.

.DESCRIPTION
  1. Starts Docker Desktop if it isn't running.
  2. Builds the POS, Inventory and Console apps for the browser, when they
     have never been built or their code changed since. The shop server hands
     out POS and Inventory at :8080/pos/ and :8080/inventory/, to this PC and
     to phones on the same Wi-Fi, as at a shop.
  3. Starts the database, the shop server (rebuilt when its code changed),
     the NK Flow control plane and a small web server for the console
     (docker compose, profile "apps").
  4. Waits until the servers answer, prints the addresses for phones, then
     opens the three apps.

  Run it from "Start NK Flow.cmd" in the project folder, or the desktop
  shortcut that scripts\create-shortcuts.ps1 makes.

.PARAMETER Rebuild
  Rebuild the apps and the server images even if nothing seems to have changed.

.PARAMETER NoBrowser
  Don't open the apps.
#>
param([switch]$Rebuild, [switch]$NoBrowser)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

function Step([string]$message) { Write-Host "==> $message" -ForegroundColor Cyan }
function Fail([string]$message) {
    Write-Host ""
    Write-Host "NK Flow didn't start: $message" -ForegroundColor Red
    exit 1
}

# Native commands write progress to stderr; that isn't an error.
function Run([string]$exe, [string[]]$arguments) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $exe @arguments | Out-Host
    $code = $LASTEXITCODE
    $ErrorActionPreference = $old
    return $code
}

# 1. Docker -------------------------------------------------------------------
Step 'Checking Docker'
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Fail 'Docker Desktop is not installed. Install it from https://www.docker.com/products/docker-desktop/ and run this again.'
}
$old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
docker info *> $null
$dockerUp = $LASTEXITCODE -eq 0
$ErrorActionPreference = $old
if (-not $dockerUp) {
    $desktop = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
    if (-not (Test-Path $desktop)) { Fail "Docker isn't running and Docker Desktop wasn't found. Start Docker yourself." }
    Step 'Starting Docker Desktop (this can take a minute)'
    Start-Process $desktop
    $deadline = (Get-Date).AddMinutes(3)
    do {
        Start-Sleep -Seconds 3
        $ErrorActionPreference = 'Continue'
        docker info *> $null
        $dockerUp = $LASTEXITCODE -eq 0
        $ErrorActionPreference = $old
    } until ($dockerUp -or (Get-Date) -gt $deadline)
    if (-not $dockerUp) { Fail 'Docker Desktop did not start within 3 minutes.' }
}

# 2. Settings -----------------------------------------------------------------
if (-not (Test-Path '.env')) {
    if (-not (Test-Path '.env.example')) { Fail 'No .env file and no .env.example to copy.' }
    Copy-Item '.env.example' '.env'
    Write-Host '    Created .env from .env.example with development passwords. Change them before real use.' -ForegroundColor Yellow
}

# 3. The apps -----------------------------------------------------------------
# Phones on the same Wi-Fi reach the shop server at this PC's address, and shop
# PCs reach the console's shop-facing side (8091) there; the "Connect a phone"
# QR codes and the console's sign-up links show it.
$lan = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -match '^(192\.168|10|172\.(1[6-9]|2\d|3[01]))\.' -and
        $_.InterfaceAlias -notmatch 'vEthernet|WSL|Docker|VirtualBox|VMware|Loopback' } |
    Sort-Object { -not $_.IPAddress.StartsWith('192.168.') } | Select-Object -First 1
$env:PUBLIC_URL = if ($lan) { "http://$($lan.IPAddress):8080" } else { '' }
$consolePublic = if ($lan) { "http://$($lan.IPAddress):8091" } else { 'http://localhost:8091' }

# POS and Inventory are built like the installer's, for the shop server to
# hand out; the console is served by the small web server on 5103.
$apps = @(
    @{ Name = 'POS';       Dir = 'apps\pos_app';       Out = 'build\web-shop'; Base = '/pos/';       Url = 'http://localhost:8080/pos/' },
    @{ Name = 'Inventory'; Dir = 'apps\inventory_app'; Out = 'build\web-shop'; Base = '/inventory/'; Url = 'http://localhost:8080/inventory/' },
    @{ Name = 'Console';   Dir = 'apps\console_app';   Out = 'build\web';      Base = '';            Url = 'http://localhost:5103' }
)

function Newest([string[]]$folders) {
    # A single file is read as itself: "Get-ChildItem file -Recurse" would walk its whole folder.
    $files = foreach ($f in $folders) {
        if (Test-Path $f -PathType Leaf) { Get-Item $f }
        elseif (Test-Path $f) { Get-ChildItem $f -Recurse -File -ErrorAction SilentlyContinue }
    }
    if (-not $files) { return [datetime]::MinValue }
    return ($files | Measure-Object -Property LastWriteTime -Maximum).Maximum
}

$coreChanged = Newest @('packages\core\lib')
foreach ($app in $apps) {
    $index = Join-Path $app.Dir "$($app.Out)\index.html"
    $built = if (Test-Path $index) { (Get-Item $index).LastWriteTime } else { [datetime]::MinValue }
    $changed = Newest @((Join-Path $app.Dir 'lib'), (Join-Path $app.Dir 'web'), (Join-Path $app.Dir 'pubspec.yaml'))
    if ($coreChanged -gt $changed) { $changed = $coreChanged }
    # The console's links carry this PC's address: rebuild it when that moved.
    $marker = Join-Path $app.Dir "$($app.Out)\nkflow-public-url.txt"
    $moved = $app.Name -eq 'Console' -and (-not (Test-Path $marker) -or (Get-Content $marker -Raw).Trim() -ne $consolePublic)
    if ($Rebuild -or $moved -or $changed -gt $built) {
        if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
            Fail "The $($app.Name) app needs building and Flutter isn't installed (or isn't on PATH)."
        }
        Step "Building the $($app.Name) app (a few minutes the first time)"
        Push-Location $app.Dir
        $flutterArgs = @('build', 'web', '--release', '--no-tree-shake-icons', '--no-web-resources-cdn', '--output', $app.Out)
        if ($app.Base) { $flutterArgs += @('--base-href', $app.Base, '--dart-define=SERVED_BY_SHOP=true') }
        if ($app.Name -eq 'Console') { $flutterArgs += "--dart-define=PUBLIC_CONSOLE_URL=$consolePublic" }
        $code = Run 'flutter' $flutterArgs
        if ($code -eq 0 -and $app.Name -eq 'Console') { Set-Content -Path $marker -Value $consolePublic -Encoding ascii }
        Pop-Location
        if ($code -ne 0) { Fail "building the $($app.Name) app failed (see above)." }
    } else {
        Step "$($app.Name) app is up to date"
    }
}

# 4. The servers --------------------------------------------------------------
# The server images are rebuilt when the backend's code is newer than them.
$old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$created = docker image inspect inventory_system-api --format '{{.Created}}' 2>$null
$ErrorActionPreference = $old
$imageTime = if ($created) { [datetime]::Parse($created) } else { [datetime]::MinValue }
$backendChanged = (Newest @('backend')) -gt $imageTime

Step 'Starting the database, servers and apps'
# Plain progress: the default live display needs a console it can draw in,
# and fails ("failed to get console") when this runs from Start NK Flow.cmd.
$composeArgs = @('compose', '--progress', 'plain', '--profile', 'apps', 'up', '-d')
if ($Rebuild -or $backendChanged) {
    if (-not $Rebuild) { Write-Host '    The server code changed: rebuilding the servers.' }
    $composeArgs += '--build'
}
if ((Run 'docker' $composeArgs) -ne 0) { Fail 'docker compose could not start the services (see above).' }

Step 'Waiting for the servers to answer'
$checks = @('http://localhost:8080/healthz', 'http://localhost:8090/healthz', 'http://localhost:8080/pos/', 'http://localhost:5103/',
    'http://localhost:8091/healthz')
$deadline = (Get-Date).AddMinutes(2)
foreach ($url in $checks) {
    $ok = $false
    do {
        try {
            $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 3
            $ok = $r.StatusCode -eq 200
        } catch { Start-Sleep -Seconds 2 }
    } until ($ok -or (Get-Date) -gt $deadline)
    if (-not $ok) { Fail "$url did not answer. Check 'docker compose logs'." }
}

# 5. Open the apps ------------------------------------------------------------
Write-Host ''
Write-Host 'NK Flow is running:' -ForegroundColor Green
foreach ($app in $apps) { Write-Host ("    {0,-10} {1}" -f $app.Name, $app.Url) }
if ($lan) {
    Write-Host ''
    Write-Host 'On phones and tablets on the same Wi-Fi:' -ForegroundColor Green
    Write-Host "    POS        $env:PUBLIC_URL/pos/"
    Write-Host "    Inventory  $env:PUBLIC_URL/inventory/"
    Write-Host "    Android app: Shop server $env:PUBLIC_URL"
    Write-Host ''
    Write-Host 'For a shop PC on the same Wi-Fi (installer built with this console address):' -ForegroundColor Green
    Write-Host "    Get NK Flow page   http://$($lan.IPAddress):8091/get"
    Write-Host "    Console for shops  http://$($lan.IPAddress):8091"
    $netProfile = Get-NetConnectionProfile -InterfaceAlias $lan.InterfaceAlias -ErrorAction SilentlyContinue
    if ($netProfile -and $netProfile.NetworkCategory -eq 'Public') {
        Write-Host ''
        Write-Host ("    Windows treats ""{0}"" as a Public network and blocks phones. If it's your own Wi-Fi or MiFi:" -f $netProfile.Name) -ForegroundColor Yellow
        Write-Host '    Settings > Network & internet > Wi-Fi > (this network) > Network profile type: Private' -ForegroundColor Yellow
    }
}
Write-Host ''
Write-Host '    Stop it with "Stop NK Flow.cmd".'
if (-not $NoBrowser) {
    foreach ($app in $apps) { Start-Process $app.Url }
}
