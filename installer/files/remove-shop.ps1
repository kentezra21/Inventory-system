<#
.SYNOPSIS
  Removes Dukaflow's services, firewall rule, backup task and shortcuts. The
  uninstaller runs it. The shop's data (database, settings, backups in
  C:\ProgramData\Dukaflow) is kept unless -RemoveData is given.
#>
param(
    [string]$DataDir = (Join-Path $env:ProgramData 'Dukaflow'),
    [switch]$RemoveData
)
$ErrorActionPreference = 'Continue'
foreach ($name in @('Dukaflow', 'DukaflowDB')) {
    if (Get-Service -Name $name -ErrorAction SilentlyContinue) {
        Stop-Service $name -Force -ErrorAction SilentlyContinue
        sc.exe delete $name | Out-Null
    }
}
Get-NetFirewallRule -DisplayName 'Dukaflow' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
Unregister-ScheduledTask -TaskName 'Dukaflow backup' -Confirm:$false -ErrorAction SilentlyContinue
$desktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
Remove-Item (Join-Path $desktop 'Dukaflow POS.lnk'), (Join-Path $desktop 'Dukaflow Inventory.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Dukaflow') -Recurse -Force -ErrorAction SilentlyContinue
if ($RemoveData) {
    Remove-Item $DataDir -Recurse -Force -ErrorAction SilentlyContinue
}
exit 0
