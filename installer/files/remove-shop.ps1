<#
.SYNOPSIS
  Removes NK Flow's services, firewall rule, backup task and shortcuts. The
  uninstaller runs it. The shop's data (database, settings, backups in
  C:\ProgramData\NKFlow) is kept unless -RemoveData is given.
#>
param(
    [string]$DataDir = (Join-Path $env:ProgramData 'NKFlow'),
    [switch]$RemoveData
)
$ErrorActionPreference = 'Continue'
foreach ($name in @('NKFlow', 'NKFlowDB')) {
    if (Get-Service -Name $name -ErrorAction SilentlyContinue) {
        Stop-Service $name -Force -ErrorAction SilentlyContinue
        sc.exe delete $name | Out-Null
    }
}
Get-NetFirewallRule -DisplayName 'NK Flow' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
Unregister-ScheduledTask -TaskName 'NK Flow backup' -Confirm:$false -ErrorAction SilentlyContinue
$desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
Remove-Item (Join-Path $desktop 'NK Flow POS.lnk'), (Join-Path $desktop 'NK Flow Inventory.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\NK Flow') -Recurse -Force -ErrorAction SilentlyContinue
if ($RemoveData) {
    Remove-Item $DataDir -Recurse -Force -ErrorAction SilentlyContinue
}
exit 0
