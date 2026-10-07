<#
.SYNOPSIS
  Puts "Start Dukaflow" and "Stop Dukaflow" shortcuts on the desktop.
#>
$root = Split-Path -Parent $PSScriptRoot
$desktop = [Environment]::GetFolderPath('Desktop')
$shell = New-Object -ComObject WScript.Shell
$icon = Join-Path $root 'apps\pos_app\windows\runner\resources\app_icon.ico'

foreach ($name in @('Start Dukaflow', 'Stop Dukaflow')) {
    $link = $shell.CreateShortcut((Join-Path $desktop "$name.lnk"))
    $link.TargetPath = Join-Path $root "$name.cmd"
    $link.WorkingDirectory = $root
    if (Test-Path $icon) { $link.IconLocation = $icon }
    $link.Description = "$name (servers and apps)"
    $link.Save()
    Write-Host "Created '$name' on the desktop."
}
