# Draws Reach's icon (a screen with a pointer that reaches out of it) for the phone and the PC. Run it after changing it.
Add-Type -AssemblyName System.Drawing
$root = Split-Path $PSScriptRoot
function New-Icon([int]$n, [bool]$round) {
  $b = New-Object Drawing.Bitmap $n, $n, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [Drawing.Graphics]::FromImage($b); $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
  $k = $n / 1024.0
  function Rounded($x, $y, $w, $h, $r) { $p = New-Object Drawing.Drawing2D.GraphicsPath; $d = 2 * $r
    $p.AddArc($x, $y, $d, $d, 180, 90); $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90); $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90); $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90); $p.CloseFigure(); $p }
  $back = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.PointF 0, 0), (New-Object Drawing.PointF 0, $n), ([Drawing.Color]::FromArgb(44, 49, 60)), ([Drawing.Color]::FromArgb(18, 20, 25))
  if ($round) { $g.FillPath($back, (Rounded 0 0 ($n - 0.5) ($n - 0.5) (220 * $k))) } else { $g.FillRectangle($back, 0, 0, $n, $n) }
  $pen = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(150, 160, 178)), (46 * $k)
  $g.DrawPath($pen, (Rounded (190 * $k) (250 * $k) (644 * $k) (430 * $k) (64 * $k)))
  $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
  $g.DrawLine($pen, 400 * $k, 800 * $k, 500 * $k, 800 * $k)
  $pts = @(@(500, 420), @(500, 850), @(604, 752), @(672, 900), @(752, 864), @(686, 720), @(824, 712)) | ForEach-Object { New-Object Drawing.PointF ($_[0] * $k), ($_[1] * $k) }
  $edge = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(24, 27, 33)), (76 * $k); $edge.LineJoin = 'Round'
  $g.DrawPolygon($edge, [Drawing.PointF[]]$pts)
  $blue = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(125, 184, 255))
  $fill = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(125, 184, 255)), (22 * $k); $fill.LineJoin = 'Round'
  $g.FillPolygon($blue, [Drawing.PointF[]]$pts); $g.DrawPolygon($fill, [Drawing.PointF[]]$pts)
  $g.Dispose(); $b
}
$i = New-Icon 1024 $false
# Apple takes no see-through icons
$flat = New-Object Drawing.Bitmap 1024, 1024, ([Drawing.Imaging.PixelFormat]::Format24bppRgb); $g = [Drawing.Graphics]::FromImage($flat); $g.DrawImage($i, 0, 0, 1024, 1024); $g.Dispose()
$flat.Save("$root\ios\App\Assets.xcassets\AppIcon.appiconset\icon.png")
$pngs = foreach ($n in 16, 20, 24, 32, 48, 256) { $m = New-Object IO.MemoryStream; (New-Icon $n $true).Save($m, [Drawing.Imaging.ImageFormat]::Png); , @($n, $m.ToArray()) }
$o = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $o
$w.Write([int16]0); $w.Write([int16]1); $w.Write([int16]$pngs.Count); $at = 6 + 16 * $pngs.Count
foreach ($p in $pngs) { $w.Write([byte]($p[0] % 256)); $w.Write([byte]($p[0] % 256)); $w.Write([int16]0); $w.Write([int16]1); $w.Write([int16]32); $w.Write([int]$p[1].Length); $w.Write([int]$at); $at += $p[1].Length }
foreach ($p in $pngs) { $w.Write([byte[]]$p[1]) }
[IO.File]::WriteAllBytes("$root\pc\Reach.ico", $o.ToArray())
