# Lets the phone reach Reach at home: one firewall rule (Reach.exe only, UDP 47800, from the same network only, networks
# marked Private only), and marks the Wi-Fi this PC is on now as Private. The owner agreed to both on 1 January 2027.
# Needs administrator rights.   Undo: allow.ps1 -Undo
param([switch]$Undo)
$ErrorActionPreference = 'Stop'; $name = 'Reach-UDP-47800'; $log = "$PSScriptRoot\out\allow.txt"
try {
  $p = Get-NetConnectionProfile -InterfaceAlias 'Wi-Fi'
  Get-NetFirewallRule -Name $name -ErrorAction SilentlyContinue | Remove-NetFirewallRule
  if ($Undo) { Set-NetConnectionProfile -InterfaceIndex $p.InterfaceIndex -NetworkCategory Public }
  else {
    Set-NetConnectionProfile -InterfaceIndex $p.InterfaceIndex -NetworkCategory Private
    New-NetFirewallRule -Name $name -DisplayName 'Reach (iPhone on the home Wi-Fi)' -Direction Inbound -Action Allow -Program "$PSScriptRoot\Reach.exe" -Protocol UDP -LocalPort 47800 -RemoteAddress LocalSubnet -Profile Private | Out-Null
  }
  $r = Get-NetFirewallRule -Name $name -ErrorAction SilentlyContinue
  $t = "Wi-Fi: $((Get-NetConnectionProfile -InterfaceAlias 'Wi-Fi').NetworkCategory)`nrule: "
  $t += if ($r) { "$($r.Action), $($r.Profile), from $(($r | Get-NetFirewallAddressFilter).RemoteAddress), port $(($r | Get-NetFirewallPortFilter).LocalPort), $(($r | Get-NetFirewallApplicationFilter).Program)" } else { 'none' }
  $t | Out-File $log -Encoding utf8
} catch { "failed: $_" | Out-File $log -Encoding utf8; exit 1 }
