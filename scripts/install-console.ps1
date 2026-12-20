<#
.SYNOPSIS
  Installs the NK Flow Console on this PC, connected to the live console on
  the VPS, with a shortcut on the desktop.

.DESCRIPTION
  Builds the console's web app and a small program that shows it in its own
  window, and puts both in %LOCALAPPDATA%\NKFlow\Console. This PC must be on
  the tailnet. Run it again after changing the console app.

.EXAMPLE
  .\scripts\install-console.ps1
#>
param(
    # The control plane's private address, from `tailscale serve`.
    [string]$ControlUrl = 'https://nkflow-vps.tail7fa83d.ts.net',
    # Where shop owners reach it: the links in messages the console writes.
    [string]$PublicUrl = 'https://console.nkflow.tech',
    # http://localhost:<port> must be in CONTROL_CORS_ORIGINS on the VPS.
    [int]$Port = 5199,
    [string]$Version = '1.0.0'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'apps\console_app'
$launcher = Join-Path $root 'installer\launcher'
$icon = Join-Path $app 'windows\runner\resources\app_icon.ico'
$target = Join-Path $env:LOCALAPPDATA 'NKFlow\Console'
$exe = Join-Path $target 'NK Flow Console.exe'

function Step([string]$m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Run([string]$exe, [string[]]$arguments) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $exe @arguments | Out-Host
    $code = $LASTEXITCODE; $ErrorActionPreference = $old
    if ($code -ne 0) { throw "$exe $($arguments -join ' ') failed ($code)" }
}

Step 'Building the console'
Push-Location $app
try {
    Run 'flutter' @('build', 'web', '--release', '--no-tree-shake-icons', '--no-web-resources-cdn',
        "--dart-define=CONTROL_URL=$ControlUrl", "--dart-define=PUBLIC_CONSOLE_URL=$PublicUrl", '--output', 'build\web-live')
} finally { Pop-Location }

Step 'Building its window'
Get-Process 'NK Flow Console' -ErrorAction SilentlyContinue | Stop-Process -Force
New-Item -ItemType Directory -Force -Path $target | Out-Null
$syso = Join-Path $launcher 'console\rsrc_windows_amd64.syso'
Push-Location $launcher
try {
    Run 'go' @('run', './mkres', '-ico', $icon, '-name', 'NK Flow Console', '-version', $Version, '-out', $syso)
    Run 'go' @('build', '-trimpath', "-ldflags=-s -w -H windowsgui -X main.controlURL=$ControlUrl -X main.port=$Port", '-o', $exe, './console')
} finally {
    Remove-Item $syso -ErrorAction SilentlyContinue
    Pop-Location
}

$web = Join-Path $target 'web'
if (Test-Path $web) { Remove-Item $web -Recurse -Force }
Copy-Item (Join-Path $app 'build\web-live') $web -Recurse

Step 'Adding the desktop shortcut'
$link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'NK Flow Console.lnk'))
$link.TargetPath = $exe
$link.WorkingDirectory = $target
$link.Description = 'NK Flow Console (live, over Tailscale)'
$link.Save()
Write-Host "Installed. Open 'NK Flow Console' on the desktop." -ForegroundColor Green
