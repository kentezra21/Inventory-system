<#
.SYNOPSIS
  Sets up Dukaflow on the shop's computer. The installer runs it (as
  administrator) after copying the files; running it again repairs or
  upgrades an installation and keeps the shop's data.

.DESCRIPTION
  1. Creates the shop's database (its own PostgreSQL, port 5433, reachable
     only from this computer) and runs it as the Windows service DukaflowDB.
  2. Writes the server's settings to C:\ProgramData\Dukaflow\dukaflow.env,
     readable only by administrators and Windows itself.
  3. Runs the Dukaflow server as the Windows service "Dukaflow", started with
     Windows and restarted if it stops.
  4. Lets phones and tablets on the shop's network reach it (firewall rule,
     private networks only).
  5. Backs the database up every night (14 days kept).
  6. Adds "Dukaflow POS" and "Dukaflow Inventory" to the desktop and Start menu.
#>
param(
    [Parameter(Mandatory)] [string]$InstallDir,
    [string]$OwnerEmail = '',
    [string]$OwnerPassword = '',
    [string]$OwnerName = '',
    # A file with the owner's email, password and name on three lines (the
    # installer's way of passing the password); deleted once read.
    [string]$OwnerFile = '',
    [string]$ControlUrl = '',
    [int]$Port = 8080,
    [string]$DataDir = (Join-Path $env:ProgramData 'Dukaflow')
)

$ErrorActionPreference = 'Stop'
if ($OwnerFile -and (Test-Path $OwnerFile)) {
    $owner = @(Get-Content $OwnerFile -Encoding UTF8)
    Remove-Item $OwnerFile -Force
    $OwnerEmail = $owner[0]; $OwnerPassword = $owner[1]
    if ($owner.Count -gt 2) { $OwnerName = $owner[2] }
}
$log = Join-Path $DataDir 'logs\setup.log'
New-Item -ItemType Directory -Force -Path (Join-Path $DataDir 'logs'), (Join-Path $DataDir 'backups') | Out-Null
Start-Transcript -Path $log -Append | Out-Null

function Step([string]$m) { Write-Host "==> $m" }
function Fail([string]$m) { Write-Host "ERROR: $m"; Stop-Transcript | Out-Null; exit 1 }
function Secret([int]$bytes) {
    # Hex, so it is safe inside a database URL and a settings file.
    $b = New-Object byte[] $bytes
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b)
    return -join ($b | ForEach-Object { $_.ToString('x2') })
}
function PortFree([int]$p) { -not (Get-NetTCPConnection -State Listen -LocalPort $p -ErrorAction SilentlyContinue) }
function Native([string]$exe, [string[]]$arguments) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $exe @arguments 2>&1 | ForEach-Object { Write-Host $_ }
    $code = $LASTEXITCODE; $ErrorActionPreference = $old
    return $code
}

$pg = Join-Path $InstallDir 'pgsql\bin'
$server = Join-Path $InstallDir 'server\dukaflow-server.exe'
$envFile = Join-Path $DataDir 'dukaflow.env'
$pgData = Join-Path $DataDir 'pgdata'
$dbPort = 5433
if (-not (Test-Path $server)) { Fail "The Dukaflow server isn't in $InstallDir." }

# 1. Database -----------------------------------------------------------------
$dbService = Get-Service -Name 'DukaflowDB' -ErrorAction SilentlyContinue
if (-not (Test-Path (Join-Path $pgData 'PG_VERSION'))) {
    Step 'Creating the shop database'
    $dbPassword = Secret 24
    $pwFile = Join-Path $env:TEMP "dukaflow-pw-$PID.txt"
    Set-Content -Path $pwFile -Value $dbPassword -NoNewline -Encoding ascii
    New-Item -ItemType Directory -Force -Path $pgData | Out-Null
    $code = Native (Join-Path $pg 'initdb.exe') @('-D', $pgData, '-U', 'dukaflow', "--pwfile=$pwFile", '-E', 'UTF8',
        '--locale=C', '--auth-local=scram-sha-256', '--auth-host=scram-sha-256')
    Remove-Item $pwFile -Force
    if ($code -ne 0) { Fail 'Creating the database failed (see above).' }
    # Only this computer, on its own port, so it never clashes with another PostgreSQL.
    Add-Content -Path (Join-Path $pgData 'postgresql.conf') -Encoding ascii -Value @"

# Dukaflow
port = $dbPort
listen_addresses = 'localhost'
max_connections = 50
shared_buffers = 128MB
"@
} else {
    Step 'Keeping the existing shop database'
    $dbPassword = $null
}
# The database runs as the built-in NETWORK SERVICE account; it must own its folder.
Native 'icacls.exe' @($pgData, '/grant', '*S-1-5-20:(OI)(CI)F', '/T', '/Q') | Out-Null
if (-not $dbService) {
    Step 'Registering the database service'
    if ((Native (Join-Path $pg 'pg_ctl.exe') @('register', '-N', 'DukaflowDB', '-D', $pgData, '-S', 'auto',
            '-U', 'NT AUTHORITY\NetworkService')) -ne 0) { Fail 'Could not register the database service.' }
}
Start-Service DukaflowDB
$deadline = (Get-Date).AddSeconds(60)
do {
    Start-Sleep -Seconds 1
    $ready = (Native (Join-Path $pg 'pg_isready.exe') @('-h', 'localhost', '-p', "$dbPort")) -eq 0
} until ($ready -or (Get-Date) -gt $deadline)
if (-not $ready) { Fail 'The database did not start.' }

# 2. Settings -----------------------------------------------------------------
if (Test-Path $envFile) {
    Step 'Keeping the existing settings'
    $settings = Get-Content $envFile
    $portLine = $settings | Where-Object { $_ -like 'HTTP_ADDR=*' } | Select-Object -First 1
    if ($portLine) { $Port = [int]($portLine -replace '.*:', '') }
} else {
    if (-not $dbPassword) { Fail "The database exists but $envFile is missing. Restore it from a backup, or remove $pgData to start afresh." }
    Step 'Writing the server settings'
    $env:PGPASSWORD = $dbPassword
    Native (Join-Path $pg 'createdb.exe') @('-h', 'localhost', '-p', "$dbPort", '-U', 'dukaflow', 'dukaflow') | Out-Null
    Remove-Item Env:\PGPASSWORD
    $chosen = $Port
    while (-not (PortFree $chosen) -and $chosen -lt $Port + 20) { $chosen++ }
    if (-not (PortFree $chosen)) { Fail "Ports $Port to $($Port + 20) are all in use." }
    if ($chosen -ne $Port) { Write-Host "    Port $Port is taken; using $chosen." }
    $Port = $chosen
    $lines = @(
        '# Dukaflow server settings. Restart the "Dukaflow" service after changing them.',
        'APP_ENV=production',
        "HTTP_ADDR=:$Port",
        "DATABASE_URL=postgres://dukaflow:$dbPassword@localhost:$dbPort/dukaflow?sslmode=disable",
        "JWT_SECRET=$(Secret 48)",
        "WEB_DIR=$(Join-Path $InstallDir 'web')",
        "LOG_FILE=$(Join-Path $DataDir 'logs\server.log')",
        'CORS_ORIGINS=*',
        'SHOP_TIMEZONE=Africa/Nairobi'
    )
    if ($ControlUrl) { $lines += "CONTROL_URL=$ControlUrl" }
    if ($OwnerEmail -and $OwnerPassword) {
        $lines += "SEED_OWNER_EMAIL=$OwnerEmail", "SEED_OWNER_PASSWORD=$OwnerPassword", "SEED_OWNER_NAME=$OwnerName"
    }
    Set-Content -Path $envFile -Value $lines -Encoding ascii
}
# Only administrators and Windows itself may read it: it holds the database password.
Native 'icacls.exe' @($envFile, '/inheritance:r', '/grant:r', '*S-1-5-32-544:F', '*S-1-5-18:F', '/Q') | Out-Null

# 3. Server service -----------------------------------------------------------
$binPath = "`"$server`" -config `"$envFile`""
if (Get-Service -Name 'Dukaflow' -ErrorAction SilentlyContinue) {
    Step 'Updating the Dukaflow service'
    Stop-Service Dukaflow -Force -ErrorAction SilentlyContinue
    Native 'sc.exe' @('config', 'Dukaflow', 'binPath=', $binPath, 'start=', 'auto', 'depend=', 'DukaflowDB') | Out-Null
} else {
    Step 'Registering the Dukaflow service'
    if ((Native 'sc.exe' @('create', 'Dukaflow', 'binPath=', $binPath, 'start=', 'auto', 'depend=', 'DukaflowDB',
            'DisplayName=', 'Dukaflow shop server')) -ne 0) { Fail 'Could not register the Dukaflow service.' }
    Native 'sc.exe' @('description', 'Dukaflow', 'Runs the shop''s Dukaflow server: the till, stock and the dashboard.') | Out-Null
}
# Restart it if it ever stops on its own.
Native 'sc.exe' @('failure', 'Dukaflow', 'reset=', '86400', 'actions=', 'restart/5000/restart/10000/restart/60000') | Out-Null
Start-Service Dukaflow

Step 'Waiting for the server'
$deadline = (Get-Date).AddSeconds(90)
$up = $false
do {
    Start-Sleep -Seconds 2
    try { $up = (Invoke-WebRequest -Uri "http://localhost:$Port/healthz" -UseBasicParsing -TimeoutSec 3).StatusCode -eq 200 } catch {}
} until ($up -or (Get-Date) -gt $deadline)
if (-not $up) { Fail "The server did not answer. See $(Join-Path $DataDir 'logs\server.log')." }

# The owner account now exists: don't keep its password on disk.
$settings = Get-Content $envFile | Where-Object { $_ -notlike 'SEED_OWNER_PASSWORD=*' }
Set-Content -Path $envFile -Value $settings -Encoding ascii

# 4. Network ------------------------------------------------------------------
Step 'Letting phones on the shop network connect'
Get-NetFirewallRule -DisplayName 'Dukaflow' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName 'Dukaflow' -Description 'Phones and tablets on the shop network reach the Dukaflow server.' `
    -Direction Inbound -Protocol TCP -LocalPort $Port -Profile Private, Domain -Action Allow | Out-Null

# 5. Nightly backup -----------------------------------------------------------
Step 'Scheduling nightly backups'
$backup = Join-Path $InstallDir 'scripts\backup-shop.ps1'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$backup`" -InstallDir `"$InstallDir`" -DataDir `"$DataDir`""
$trigger = New-ScheduledTaskTrigger -Daily -At '23:30'
$settingsTask = New-ScheduledTaskSettingsSet -StartWhenAvailable -DontStopIfGoingOnBatteries -AllowStartIfOnBatteries
Register-ScheduledTask -TaskName 'Dukaflow backup' -Action $action -Trigger $trigger -Settings $settingsTask `
    -User 'SYSTEM' -RunLevel Highest -Force | Out-Null

# 6. Shortcuts ----------------------------------------------------------------
Step 'Adding shortcuts'
$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
$shell = New-Object -ComObject WScript.Shell
$menu = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Dukaflow'
New-Item -ItemType Directory -Force -Path $menu | Out-Null
foreach ($app in @(@{ Name = 'Dukaflow POS'; Path = 'pos'; Icon = 'pos.ico' }, @{ Name = 'Dukaflow Inventory'; Path = 'inventory'; Icon = 'inventory.ico' })) {
    $url = "http://localhost:$Port/$($app.Path)/"
    foreach ($folder in @([Environment]::GetFolderPath('CommonDesktopDirectory'), $menu)) {
        $link = $shell.CreateShortcut((Join-Path $folder "$($app.Name).lnk"))
        if ($edge) {
            # Its own window, without the browser's address bar.
            $link.TargetPath = $edge
            $link.Arguments = "--app=$url"
        } else {
            $link.TargetPath = $url
        }
        $icon = Join-Path $InstallDir "icons\$($app.Icon)"
        if (Test-Path $icon) { $link.IconLocation = $icon }
        $link.Description = $app.Name
        $link.Save()
    }
}

Write-Host ''
Write-Host "Dukaflow is installed. The server is at http://localhost:$Port/"
Stop-Transcript | Out-Null
exit 0
