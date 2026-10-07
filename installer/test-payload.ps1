<#
.SYNOPSIS
  Tries the built installer payload on this computer without installing it:
  no services, firewall rules or shortcuts, nothing outside a temp folder.

.DESCRIPTION
  Starts the bundled PostgreSQL (port 5434) and the server (port 8097) from
  installer\out\payload, checks the apps are served and an owner can sign in,
  then stops both and deletes the temp folder. With -Keep it leaves them
  running so you can open http://localhost:8097/ yourself; run it again with
  -Stop afterwards.
#>
param([switch]$Keep, [switch]$Stop, [string]$ControlUrl = '')

$ErrorActionPreference = 'Stop'
$payload = Join-Path $PSScriptRoot 'out\payload'
$work = Join-Path $env:TEMP 'dukaflow-payload-test'
$pg = Join-Path $payload 'pgsql\bin'
$dbPort = 5434; $port = 8097

function Step([string]$m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Native([string]$exe, [string[]]$arguments) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $exe @arguments 2>&1 | Out-Host
    $code = $LASTEXITCODE; $ErrorActionPreference = $old
    return $code
}
function StopAll {
    Get-Process dukaflow-server -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$payload*" } | Stop-Process -Force
    if (Test-Path "$work\pgdata\postmaster.pid") { Native (Join-Path $pg 'pg_ctl.exe') @('stop', '-D', "$work\pgdata", '-m', 'fast') | Out-Null }
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}

if ($Stop) { StopAll; Write-Host 'Stopped and cleaned up.'; exit 0 }
if (-not (Test-Path (Join-Path $payload 'server\dukaflow-server.exe'))) { throw 'Build the payload first: build-installer.ps1' }
StopAll
New-Item -ItemType Directory -Force -Path $work | Out-Null

Step 'Starting the bundled database'
Set-Content "$work\pw.txt" 'test-db-password' -NoNewline -Encoding ascii
if ((Native (Join-Path $pg 'initdb.exe') @('-D', "$work\pgdata", '-U', 'dukaflow', "--pwfile=$work\pw.txt", '-E', 'UTF8', '--locale=C', '--auth=scram-sha-256')) -ne 0) { throw 'initdb failed' }
# Started on its own: the database would otherwise hold this script's output open.
$ctl = Start-Process -FilePath (Join-Path $pg 'pg_ctl.exe') -PassThru -WindowStyle Hidden -ArgumentList @(
    'start', '-D', "`"$work\pgdata`"", '-l', "`"$work\pg.log`"", '-o', "`"-p $dbPort -c listen_addresses=localhost`"", '-w')
$ctl.WaitForExit()
if ($ctl.ExitCode -ne 0) { Get-Content "$work\pg.log" -Tail 10; throw 'database did not start' }
$env:PGPASSWORD = 'test-db-password'
if ((Native (Join-Path $pg 'createdb.exe') @('-h', 'localhost', '-p', "$dbPort", '-U', 'dukaflow', 'dukaflow')) -ne 0) { throw 'createdb failed' }

Step 'Starting the server'
$settings = @(
    "HTTP_ADDR=:$port", "DATABASE_URL=postgres://dukaflow:test-db-password@localhost:$dbPort/dukaflow?sslmode=disable",
    "JWT_SECRET=$('x' * 48)", "WEB_DIR=$payload\web", "LOG_FILE=$work\server.log", 'APP_ENV=production',
    'SEED_OWNER_EMAIL=owner@test.shop', 'SEED_OWNER_PASSWORD=test-owner-pass', 'SEED_OWNER_NAME=Test Owner'
)
if ($ControlUrl) { $settings += "CONTROL_URL=$ControlUrl" }
Set-Content "$work\dukaflow.env" $settings -Encoding ascii
Start-Process -FilePath (Join-Path $payload 'server\dukaflow-server.exe') -ArgumentList '-config', "`"$work\dukaflow.env`"" -WindowStyle Hidden
$deadline = (Get-Date).AddSeconds(60)
do { Start-Sleep 1; try { $up = (Invoke-WebRequest "http://localhost:$port/healthz" -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200 } catch { $up = $false } } until ($up -or (Get-Date) -gt $deadline)
if (-not $up) { Get-Content "$work\server.log" -Tail 20; throw 'server did not start' }

Step 'Checking'
$results = [ordered]@{}
foreach ($p in '/pos/', '/inventory/', '/pos/today') {
    $r = Invoke-WebRequest "http://localhost:$port$p" -UseBasicParsing
    $results[$p] = "$($r.StatusCode) $(([regex]'<title>([^<]*)</title>').Match($r.Content).Groups[1].Value)"
}
$login = Invoke-RestMethod "http://localhost:$port/api/v1/auth/login" -Method Post -ContentType 'application/json' `
    -Body '{"email":"owner@test.shop","password":"test-owner-pass"}'
$results['owner signs in'] = "$($login.user.name) ($($login.user.role))"
$h = @{ Authorization = "Bearer $($login.access_token)" }
$results['activation'] = (Invoke-RestMethod "http://localhost:$port/api/v1/activation" -Headers $h).state
$results['licence'] = (Invoke-RestMethod "http://localhost:$port/api/v1/license" -Headers $h).license.billing
$results['phone addresses'] = ((Invoke-RestMethod "http://localhost:$port/api/v1/connect").urls -join ', ')
$results['pinned'] = [bool](Select-String -Path "$work\server.log" -Pattern '"pinned":true' -Quiet)
$results | Format-Table -AutoSize | Out-Host

if ($Keep) {
    Write-Host "Running at http://localhost:$port/ (owner@test.shop / test-owner-pass). Stop with: test-payload.ps1 -Stop"
} else {
    StopAll
    Write-Host 'Stopped and cleaned up.'
}
