# Opens Reach like a person does and checks that its window can be seen. Presses only Reach's own buttons.
#   window-test.ps1           Reach must not be connected to a phone: it is closed and started again
param([string]$Exe = "$PSScriptRoot\..\Reach.exe")
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms
Add-Type 'using System;using System.Runtime.InteropServices;public static class N{[DllImport("user32.dll")]public static extern bool ShowWindow(IntPtr h,int c);[DllImport("user32.dll")]public static extern bool PostMessage(IntPtr h,int m,IntPtr w,IntPtr l);[DllImport("user32.dll")]public static extern bool SetWindowPos(IntPtr h,IntPtr a,int x,int y,int w,int t,int f);[DllImport("user32.dll")]public static extern bool IsWindowVisible(IntPtr h);[DllImport("user32.dll")]public static extern bool IsIconic(IntPtr h);[DllImport("user32.dll")]public static extern IntPtr GetForegroundWindow();[DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr h,out R r);[DllImport("user32.dll",CharSet=CharSet.Unicode)]public static extern IntPtr FindWindow(string c,string t);public struct R{public int a,b,c,d;}}'
$bad = 0
function Seen($what) {
  $h = [N]::FindWindow([NullString]::Value, 'Reach'); $r = New-Object N+R; [void][N]::GetWindowRect($h, [ref]$r)
  $box = [Drawing.Rectangle]::FromLTRB($r.a, $r.b, $r.c, $r.d); $on = $false
  foreach ($s in [Windows.Forms.Screen]::AllScreens) { if ([Drawing.Rectangle]::Intersect($s.Bounds, $box).Width -gt 200) { $on = $true } }
  $ok = $on -and [N]::IsWindowVisible($h) -and -not [N]::IsIconic($h)
  "$(if ($ok) { 'right' } else { 'WRONG' }): $what (at $($r.a),$($r.b), in front: $([N]::GetForegroundWindow() -eq $h))"
  if (-not $ok) { $script:bad++ }
}
function Press($id) {
  $w = [Windows.Automation.AutomationElement]::FromHandle([N]::FindWindow([NullString]::Value, 'Reach'))
  $c = New-Object Windows.Automation.PropertyCondition ([Windows.Automation.AutomationElement]::AutomationIdProperty), $id
  $b = $w.FindFirst('Descendants', $c); if ($b) { $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); $true } else { $false }
}
function Open-Again { Start-Process explorer.exe $Exe; Start-Sleep -Milliseconds 2200 }
$Exe = (Resolve-Path $Exe).Path
Get-Process | Where-Object { $_.ProcessName -like 'Reach*' } | Stop-Process; Start-Sleep 1
Open-Again; Seen 'it opens'
$h = [N]::FindWindow([NullString]::Value, 'Reach')
[void][N]::PostMessage($h, 0x10, 0, 0); Start-Sleep 1; Open-Again; Seen 'closed, then opened again'
[void](Press 'Pair'); Start-Sleep -Milliseconds 500; [void][N]::ShowWindow($h, 6); Start-Sleep -Milliseconds 700
"the code goes away while it is minimized: $(Press 'PairStop')"; Start-Sleep 1
Open-Again; Seen 'minimized, changed, then opened again'
[void][N]::ShowWindow($h, 6); Start-Sleep -Milliseconds 500; [void][N]::ShowWindow($h, 9); Start-Sleep -Milliseconds 500; Seen 'minimized, then back from the taskbar'
[void][N]::ShowWindow($h, 6); Start-Sleep -Milliseconds 500; [void][N]::PostMessage($h, 0x10, 0, 0); Start-Sleep 1; Open-Again; Seen 'minimized, closed, then opened again'
[void](Press 'Pair'); Start-Sleep -Milliseconds 400; [void][N]::ShowWindow($h, 6); Start-Sleep 4; Open-Again; Seen 'minimized for 4 s with a code on show, then opened again'
[void][N]::ShowWindow($h, 6); Start-Sleep 3; [void](Press 'PairStop'); Start-Sleep 2; Open-Again; Seen 'the same, and the code went away'
[void](Press 'Pair'); [void][N]::ShowWindow($h, 6); Start-Sleep 3; [void][N]::PostMessage($h, 0x10, 0, 0); Start-Sleep 1; Open-Again; Seen 'minimized with a code, closed, then opened again'
[void][N]::SetWindowPos($h, 0, -32000, -32000, 0, 0, 0x15); Start-Sleep -Milliseconds 300; Open-Again; Seen 'lost at -32000 (as found on 1 January 2027), then opened again'
"window -- $(if ($bad) { 'FAIL' } else { 'PASS' })"; exit $bad
