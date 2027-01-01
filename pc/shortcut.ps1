# Puts Reach into the Start menu of this Windows user.   -Startup: also starts it at sign-in, without its window.
# Undo: shortcut.ps1 -Undo takes both away, shortcut.ps1 -Startup -Undo only the start at sign-in.
param([switch]$Startup, [switch]$Undo)
$menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Reach.lnk'
$auto = Join-Path ([Environment]::GetFolderPath('Startup')) 'Reach.lnk'
if ($Undo) { Remove-Item $auto -ErrorAction SilentlyContinue; if (-not $Startup) { Remove-Item $menu -ErrorAction SilentlyContinue }; "removed"; return }
function Add-Link($file, $arguments) {
  $s = (New-Object -ComObject WScript.Shell).CreateShortcut($file)
  $s.TargetPath = "$PSScriptRoot\Reach.exe"; $s.Arguments = $arguments; $s.WorkingDirectory = $PSScriptRoot; $s.Description = 'Control this PC from the iPhone'; $s.Save()
  $file
}
"Start menu: $(Add-Link $menu '')"
if ($Startup) { "At sign-in: $(Add-Link $auto '-quiet')" }
