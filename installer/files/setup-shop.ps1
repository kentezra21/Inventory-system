<#
.SYNOPSIS
  Sets up NK Flow on the shop's computer. The installer runs it (as
  administrator) after copying the files; running it again repairs or
  upgrades an installation and keeps the shop's data.

.DESCRIPTION
  1. Creates the shop's database (its own PostgreSQL, port 5433, reachable
     only from this computer) and runs it as the Windows service NKFlowDB.
  2. Writes the server's settings to C:\ProgramData\NKFlow\nkflow.env,
     readable only by administrators and Windows itself.
  3. Runs the NK Flow server as the Windows service "NKFlow", started with
     Windows and restarted if it stops.
  4. Lets phones and tablets on the shop's network reach it (firewall rule,
     private networks only).
  5. Backs the database up every night (14 days kept).
  6. Adds "NK Flow POS" and "NK Flow Inventory" to the desktop and Start menu.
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
    [string]$DataDir = (Join-Path $env:ProgramData 'NKFlow')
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
$server = Join-Path $InstallDir 'server\nkflow-server.exe'
$envFile = Join-Path $DataDir 'nkflow.env'
$pgData = Join-Path $DataDir 'pgdata'
$dbPort = 5433
if (-not (Test-Path $server)) { Fail "The NK Flow server isn't in $InstallDir." }

# 0. Visual C++ runtime --------------------------------------------------------
# PostgreSQL's programs need it; a fresh Windows often doesn't have it, or has
# one too old. If PostgreSQL won't start, (re)install the bundled copy.
$sys = Join-Path $env:WINDIR 'System32'
$hasRuntime = (Test-Path (Join-Path $sys 'vcruntime140.dll')) -and (Test-Path (Join-Path $sys 'msvcp140.dll'))
if (-not $hasRuntime -or (Native (Join-Path $pg 'initdb.exe') @('--version')) -ne 0) {
    $redist = Join-Path $InstallDir 'redist\vc_redist.x64.exe'
    if (-not (Test-Path $redist)) { Fail 'The Visual C++ runtime is missing and the installer has no copy of it.' }
    Step 'Installing the Microsoft Visual C++ runtime'
    $p = Start-Process -FilePath $redist -ArgumentList '/install', '/quiet', '/norestart' -Wait -PassThru
    # 3010: installed, a restart is wanted later; 1638: a newer one is already there.
    if ($p.ExitCode -notin 0, 3010, 1638) { Fail "Installing the Visual C++ runtime failed ($($p.ExitCode))." }
}
if ((Native (Join-Path $pg 'initdb.exe') @('--version')) -ne 0) {
    Fail 'PostgreSQL could not run on this computer (initdb --version failed).'
}

# 1. Database -----------------------------------------------------------------
$dbService = Get-Service -Name 'NKFlowDB' -ErrorAction SilentlyContinue
if (-not (Test-Path (Join-Path $pgData 'PG_VERSION'))) {
    Step 'Creating the shop database'
    # A setup that failed half-way may have left an incomplete folder.
    if (Test-Path $pgData) { Remove-Item $pgData -Recurse -Force }
    $dbPassword = Secret 24
    $pwFile = Join-Path $env:TEMP "nkflow-pw-$PID.txt"
    Set-Content -Path $pwFile -Value $dbPassword -NoNewline -Encoding ascii
    New-Item -ItemType Directory -Force -Path $pgData | Out-Null
    $code = Native (Join-Path $pg 'initdb.exe') @('-D', $pgData, '-U', 'nkflow', "--pwfile=$pwFile", '-E', 'UTF8',
        '--locale=C', '--auth-local=scram-sha-256', '--auth-host=scram-sha-256')
    Remove-Item $pwFile -Force
    if ($code -ne 0) { Fail 'Creating the database failed (see above).' }
    # Only this computer, on its own port, so it never clashes with another PostgreSQL.
    Add-Content -Path (Join-Path $pgData 'postgresql.conf') -Encoding ascii -Value @"

# NK Flow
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
    if ((Native (Join-Path $pg 'pg_ctl.exe') @('register', '-N', 'NKFlowDB', '-D', $pgData, '-S', 'auto',
            '-U', 'NT AUTHORITY\NetworkService')) -ne 0) { Fail 'Could not register the database service.' }
}
Start-Service NKFlowDB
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
    Native (Join-Path $pg 'createdb.exe') @('-h', 'localhost', '-p', "$dbPort", '-U', 'nkflow', 'nkflow') | Out-Null
    Remove-Item Env:\PGPASSWORD
    $chosen = $Port
    while (-not (PortFree $chosen) -and $chosen -lt $Port + 20) { $chosen++ }
    if (-not (PortFree $chosen)) { Fail "Ports $Port to $($Port + 20) are all in use." }
    if ($chosen -ne $Port) { Write-Host "    Port $Port is taken; using $chosen." }
    $Port = $chosen
    $lines = @(
        '# NK Flow server settings. Restart the "NKFlow" service after changing them.',
        'APP_ENV=production',
        "HTTP_ADDR=:$Port",
        "DATABASE_URL=postgres://nkflow:$dbPassword@localhost:$dbPort/nkflow?sslmode=disable",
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
# Not through sc.exe: Windows PowerShell 5.1 mangles the quotes inside binPath
# when passing it to a program, and sc.exe then only prints its help.
$binPath = "`"$server`" -config `"$envFile`""
if (Get-Service -Name 'NKFlow' -ErrorAction SilentlyContinue) {
    Step 'Updating the NK Flow service'
    Stop-Service NKFlow -Force -ErrorAction SilentlyContinue
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\NKFlow' -Name ImagePath -Value $binPath
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\NKFlow' -Name DependOnService -Value @('NKFlowDB') -Type MultiString
    Set-Service -Name NKFlow -StartupType Automatic
} else {
    Step 'Registering the NK Flow service'
    try {
        New-Service -Name 'NKFlow' -BinaryPathName $binPath -DisplayName 'NK Flow shop server' -StartupType Automatic `
            -DependsOn 'NKFlowDB' -Description 'Runs the shop''s NK Flow server: the till, stock and the dashboard.' | Out-Null
    } catch { Fail "Could not register the NK Flow service: $($_.Exception.Message)" }
}
# Restart it if it ever stops on its own.
Native 'sc.exe' @('failure', 'NKFlow', 'reset=', '86400', 'actions=', 'restart/5000/restart/10000/restart/60000') | Out-Null
try { Start-Service NKFlow } catch { Write-Host "Starting the NKFlow service: $($_.Exception.Message)" }

Step 'Waiting for the server'
$deadline = (Get-Date).AddSeconds(90)
$up = $false
do {
    Start-Sleep -Seconds 2
    try { $up = (Invoke-WebRequest -Uri "http://localhost:$Port/healthz" -UseBasicParsing -TimeoutSec 3).StatusCode -eq 200 } catch {}
} until ($up -or (Get-Date) -gt $deadline)
if (-not $up) {
    # Put everything needed to see why into this log.
    Write-Host '--- Services'
    Get-Service NKFlow, NKFlowDB -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "$($_.Name): $($_.Status)" }
    Write-Host '--- Windows service errors'
    Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Service Control Manager'; StartTime = (Get-Date).AddMinutes(-10) } `
        -ErrorAction SilentlyContinue | Where-Object { $_.Message -match 'NK Flow|NKFlow' } | Select-Object -First 5 |
        ForEach-Object { Write-Host $_.Message }
    $serverLog = Join-Path $DataDir 'logs\server.log'
    if (Test-Path $serverLog) {
        Write-Host '--- server.log (last lines)'
        Get-Content $serverLog -Tail 20 | ForEach-Object { Write-Host $_ }
    }
    Write-Host '--- Running the server directly for 10 seconds'
    Stop-Service NKFlow -Force -ErrorAction SilentlyContinue
    $out = Join-Path $env:TEMP "nkflow-try-$PID.txt"
    $env:LOG_FILE = $out
    $p = Start-Process -FilePath $server -ArgumentList '-config', "`"$envFile`"" -NoNewWindow -PassThru `
        -RedirectStandardOutput "$out.std" -RedirectStandardError "$out.err"
    if (-not $p.WaitForExit(10000)) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    Remove-Item Env:\LOG_FILE
    Start-Sleep -Seconds 1
    Get-Content $out, "$out.std", "$out.err" -ErrorAction SilentlyContinue | Select-Object -Last 30 | ForEach-Object { Write-Host $_ }
    Remove-Item $out, "$out.std", "$out.err" -Force -ErrorAction SilentlyContinue
    Fail 'The server did not start. The reason is just above.'
}

# The owner account now exists: don't keep its password on disk.
$settings = Get-Content $envFile | Where-Object { $_ -notlike 'SEED_OWNER_PASSWORD=*' }
Set-Content -Path $envFile -Value $settings -Encoding ascii

# 4. Network ------------------------------------------------------------------
Step 'Letting phones on the shop network connect'
Get-NetFirewallRule -DisplayName 'NK Flow' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName 'NK Flow' -Description 'Phones and tablets on the shop network reach the NK Flow server.' `
    -Direction Inbound -Protocol TCP -LocalPort $Port -Profile Private, Domain -Action Allow | Out-Null

# 5. Nightly backup -----------------------------------------------------------
Step 'Scheduling nightly backups'
$backup = Join-Path $InstallDir 'scripts\backup-shop.ps1'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$backup`" -InstallDir `"$InstallDir`" -DataDir `"$DataDir`""
$trigger = New-ScheduledTaskTrigger -Daily -At '23:30'
$settingsTask = New-ScheduledTaskSettingsSet -StartWhenAvailable -DontStopIfGoingOnBatteries -AllowStartIfOnBatteries
Register-ScheduledTask -TaskName 'NK Flow backup' -Action $action -Trigger $trigger -Settings $settingsTask `
    -User 'SYSTEM' -RunLevel Highest -Force | Out-Null

# 6. Shortcuts ----------------------------------------------------------------
Step 'Adding shortcuts'
# The launchers (apps\*.exe) open each app in its own window with its own
# icon, so the taskbar shows and pins NK Flow. They read the address here.
$appsDir = Join-Path $InstallDir 'apps'
if (Test-Path $appsDir) {
    Set-Content -Path (Join-Path $appsDir 'server-url.txt') -Value "http://localhost:$Port/" -Encoding ascii
}
$edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
$shell = New-Object -ComObject WScript.Shell
$menu = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\NK Flow'
New-Item -ItemType Directory -Force -Path $menu | Out-Null
foreach ($app in @(@{ Name = 'NK Flow POS'; Path = 'pos'; Icon = 'pos.ico' }, @{ Name = 'NK Flow Inventory'; Path = 'inventory'; Icon = 'inventory.ico' })) {
    $url = "http://localhost:$Port/$($app.Path)/"
    $exe = Join-Path $appsDir "$($app.Name).exe"
    foreach ($folder in @([Environment]::GetFolderPath('CommonDesktopDirectory'), $menu)) {
        $link = $shell.CreateShortcut((Join-Path $folder "$($app.Name).lnk"))
        $link.Arguments = ''
        if (Test-Path $exe) {
            $link.TargetPath = $exe
            $link.WorkingDirectory = $appsDir
        } elseif ($edge) {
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
Write-Host "NK Flow is installed. The server is at http://localhost:$Port/"
Stop-Transcript | Out-Null
exit 0
