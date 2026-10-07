<#
.SYNOPSIS
  Stops Dukaflow's servers and the apps' web server. Data is kept.
#>
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
Write-Host '==> Stopping Dukaflow' -ForegroundColor Cyan
$ErrorActionPreference = 'Continue'
docker compose --profile apps --profile tools stop
if ($LASTEXITCODE -eq 0) {
    Write-Host 'Stopped. Your data is kept; "Start Dukaflow.cmd" starts it again.' -ForegroundColor Green
} else {
    Write-Host "Couldn't stop everything (is Docker running?)." -ForegroundColor Red
    exit 1
}
