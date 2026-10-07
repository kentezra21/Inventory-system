<#
.SYNOPSIS
  Backs up the shop's database to C:\ProgramData\Dukaflow\backups and keeps
  the last 14. Runs every night as the "Dukaflow backup" task; can be run by
  hand at any time.

.DESCRIPTION
  Restore a backup on this or a new computer (after installing Dukaflow):
    pg_restore -h localhost -p 5433 -U dukaflow -d dukaflow --clean --if-exists <file>
#>
param(
    [string]$InstallDir = (Split-Path -Parent $PSScriptRoot),
    [string]$DataDir = (Join-Path $env:ProgramData 'Dukaflow'),
    [int]$Keep = 14
)
$ErrorActionPreference = 'Stop'
$envFile = Join-Path $DataDir 'dukaflow.env'
$url = (Get-Content $envFile | Where-Object { $_ -like 'DATABASE_URL=*' } | Select-Object -First 1) -replace '^DATABASE_URL=', ''
if (-not $url) { throw "No DATABASE_URL in $envFile" }
$u = [Uri]($url -replace '^postgres://', 'http://')
$user, $password = $u.UserInfo.Split(':', 2)
$env:PGPASSWORD = [Uri]::UnescapeDataString($password)
$folder = Join-Path $DataDir 'backups'
New-Item -ItemType Directory -Force -Path $folder | Out-Null
$file = Join-Path $folder ("dukaflow-{0:yyyy-MM-dd-HHmm}.dump" -f (Get-Date))
& (Join-Path $InstallDir 'pgsql\bin\pg_dump.exe') -h $u.Host -p $u.Port -U $user -Fc -f $file $u.AbsolutePath.TrimStart('/')
$code = $LASTEXITCODE
Remove-Item Env:\PGPASSWORD
if ($code -ne 0) { throw "pg_dump failed ($code)" }
Get-ChildItem $folder -Filter 'dukaflow-*.dump' | Sort-Object LastWriteTime -Descending | Select-Object -Skip $Keep | Remove-Item -Force
Write-Host "Backed up to $file"
