# Puts Reach into the Start menu of this Windows user. It does not start with Windows.   Undo: shortcut.ps1 -Undo
param([switch]$Undo)
$f = Join-Path ([Environment]::GetFolderPath('Programs')) 'Reach.lnk'
if ($Undo) { Remove-Item $f -ErrorAction SilentlyContinue; "removed"; return }
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($f)
$s.TargetPath = "$PSScriptRoot\Reach.exe"; $s.WorkingDirectory = $PSScriptRoot; $s.Description = 'Control this PC from the iPhone'; $s.Save()
"Start menu: $f"
