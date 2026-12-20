<#
.SYNOPSIS
  Sends NK Flow to the VPS: the deploy files, the server image and the web
  apps hosted shops hand out, then restarts the stack there.

.DESCRIPTION
  Runs on your PC, where Docker Desktop and Flutter are, and reaches the VPS
  over Tailscale SSH. The VPS never gets the source code: only the built
  image (nkflow-backend:local) and the built web apps (/opt/nkflow/web).

  Hosted shops' web apps are built like the installer's (SERVED_BY_SHOP, so
  they talk to the server they were opened from), into build\web-shop.

.EXAMPLE
  .\deploy\publish.ps1 -Server nkflow-vps -Version 1.2.0
  .\deploy\publish.ps1 -Server nkflow-vps -SkipWeb        # server and scripts only
  .\deploy\publish.ps1 -Server nkflow-vps -SkipImage -SkipWeb   # scripts only
#>
param(
    [Parameter(Mandatory)] [string]$Server,
    [string]$Version = 'dev',
    [string]$User = 'root',
    [string]$RemoteDir = '/opt/nkflow',
    # The VPS's processor: linux/arm64 for ARM servers.
    [string]$Platform = 'linux/amd64',
    [switch]$SkipImage,
    [switch]$SkipWeb
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path -Parent $here
$out = Join-Path $here 'out'
$target = "$User@$Server"

function Step([string]$m) { Write-Host "==> $m" -ForegroundColor Cyan }
function Run([string]$exe, [string[]]$arguments) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $exe @arguments | Out-Host
    $code = $LASTEXITCODE; $ErrorActionPreference = $old
    if ($code -ne 0) { throw "$exe $($arguments -join ' ') failed ($code)" }
}
function Remote([string]$command) { Run 'ssh' @($target, $command) }

if ($Version -notmatch '^[A-Za-z0-9._-]+$') { throw "-Version: letters, digits, dots and dashes only" }
New-Item -ItemType Directory -Force -Path $out | Out-Null

# Deploy files ----------------------------------------------------------------
Step "Sending the deploy files to ${target}:$RemoteDir"
$files = Join-Path $out 'files'
if (Test-Path $files) { Remove-Item $files -Recurse -Force }
New-Item -ItemType Directory -Force -Path $files | Out-Null
foreach ($name in @('docker-compose.yml', '.env.example', 'init.sh', 'add-shop.sh', 'backup.sh', 'reset-console-password.sh')) {
    # Linux line endings, whatever the checkout has.
    $text = [IO.File]::ReadAllText((Join-Path $here $name)) -replace "`r`n", "`n"
    [IO.File]::WriteAllText((Join-Path $files $name), $text, (New-Object Text.UTF8Encoding $false))
}
Remote "mkdir -p $RemoteDir"
Run 'scp' (@((Get-ChildItem $files -Force | ForEach-Object FullName)) + "${target}:$RemoteDir/")
Remote "chmod +x $RemoteDir/*.sh"

# Server image ----------------------------------------------------------------
if (-not $SkipImage) {
    Step "Building the server image ($Platform)"
    Run 'docker' @('build', '--platform', $Platform, '-t', 'nkflow-backend:local', '-t', "nkflow-backend:$Version",
        (Join-Path $root 'backend'))
    $tar = Join-Path $out 'nkflow-backend.tar'
    Run 'docker' @('save', '-o', $tar, 'nkflow-backend:local', "nkflow-backend:$Version")
    Step ("Sending the image ({0:N0} MB)" -f ((Get-Item $tar).Length / 1MB))
    Run 'scp' @($tar, "${target}:/tmp/nkflow-backend.tar")
    Remote 'docker load -i /tmp/nkflow-backend.tar && rm /tmp/nkflow-backend.tar'
}

# Web apps --------------------------------------------------------------------
if (-not $SkipWeb) {
    $web = Join-Path $out 'web'
    if (Test-Path $web) { Remove-Item $web -Recurse -Force }
    foreach ($app in @(@{ Name = 'pos'; Dir = 'apps\pos_app' }, @{ Name = 'inventory'; Dir = 'apps\inventory_app' })) {
        Step "Building the $($app.Name) web app"
        Push-Location (Join-Path $root $app.Dir)
        try {
            Run 'flutter' @('build', 'web', '--release', '--no-web-resources-cdn', '--base-href', "/$($app.Name)/",
                '--dart-define=SERVED_BY_SHOP=true', "--dart-define=APP_VERSION=$Version", '--output', 'build\web-shop')
        } finally { Pop-Location }
        Copy-Item (Join-Path $root "$($app.Dir)\build\web-shop") (Join-Path $web $app.Name) -Recurse
    }
    $tgz = Join-Path $out 'nkflow-web.tgz'
    Run 'tar' @('-czf', $tgz, '-C', $web, '.')
    Step ("Sending the web apps ({0:N0} MB)" -f ((Get-Item $tgz).Length / 1MB))
    Run 'scp' @($tgz, "${target}:/tmp/nkflow-web.tgz")
    # Replaced in place: running shops serve the folder, not a copy of it.
    Remote ("mkdir -p $RemoteDir/web && find $RemoteDir/web -mindepth 1 -delete && " +
        "tar -xzf /tmp/nkflow-web.tgz -C $RemoteDir/web && chmod -R a+rX $RemoteDir/web && rm /tmp/nkflow-web.tgz")
}

# Restart ---------------------------------------------------------------------
Step 'Restarting'
Remote ("cd $RemoteDir && if [ -f .env ]; then " +
    "sed -i 's/^NKFLOW_VERSION=.*/NKFLOW_VERSION=$Version/' .env && docker compose up -d; " +
    "else echo 'No .env yet. On the VPS: cd $RemoteDir && ./init.sh'; fi")
Write-Host "Published $Version to $Server." -ForegroundColor Green
