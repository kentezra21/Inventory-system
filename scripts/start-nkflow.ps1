<#
.SYNOPSIS
  Starts everything NK Flow needs on this PC and opens the apps.

.DESCRIPTION
  1. Starts Docker Desktop if it isn't running.
  2. Builds the POS, Inventory and Console apps for the browser, when they
     have never been built or their code changed since.
  3. Starts the database, the shop server, the NK Flow control plane and a
     small web server for the apps (docker compose, profile "apps").
  4. Waits until the servers answer, then opens the three apps.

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
$apps = @(
    @{ Name = 'POS';       Dir = 'apps\pos_app';       Port = 5101 },
    @{ Name = 'Inventory'; Dir = 'apps\inventory_app'; Port = 5102 },
    @{ Name = 'Console';   Dir = 'apps\console_app';   Port = 5103 }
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
    $index = Join-Path $app.Dir 'build\web\index.html'
    $built = if (Test-Path $index) { (Get-Item $index).LastWriteTime } else { [datetime]::MinValue }
    $changed = Newest @((Join-Path $app.Dir 'lib'), (Join-Path $app.Dir 'web'), (Join-Path $app.Dir 'pubspec.yaml'))
    if ($coreChanged -gt $changed) { $changed = $coreChanged }
    if ($Rebuild -or $changed -gt $built) {
        if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
            Fail "The $($app.Name) app needs building and Flutter isn't installed (or isn't on PATH)."
        }
        Step "Building the $($app.Name) app (a few minutes the first time)"
        Push-Location $app.Dir
        $code = Run 'flutter' @('build', 'web', '--release', '--no-tree-shake-icons', '--no-web-resources-cdn')
        Pop-Location
        if ($code -ne 0) { Fail "building the $($app.Name) app failed (see above)." }
    } else {
        Step "$($app.Name) app is up to date"
    }
}

# 4. The servers --------------------------------------------------------------
Step 'Starting the database, servers and apps'
$composeArgs = @('compose', '--profile', 'apps', 'up', '-d')
if ($Rebuild) { $composeArgs += '--build' }
if ((Run 'docker' $composeArgs) -ne 0) { Fail 'docker compose could not start the services (see above).' }

Step 'Waiting for the servers to answer'
$checks = @('http://localhost:8080/healthz', 'http://localhost:8090/healthz', 'http://localhost:5101/')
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
foreach ($app in $apps) { Write-Host ("    {0,-10} http://localhost:{1}" -f $app.Name, $app.Port) }
Write-Host '    Stop it with "Stop NK Flow.cmd".'
if (-not $NoBrowser) {
    foreach ($app in $apps) { Start-Process "http://localhost:$($app.Port)" }
}
