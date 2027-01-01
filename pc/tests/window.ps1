# Draws the PC's window to a picture without starting Reach, to look at its design.
param([string]$Out = "$PSScriptRoot\..\out\window.png")
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$w = [Windows.Markup.XamlReader]::Load([IO.File]::OpenRead("$PSScriptRoot\..\src\Window.xaml"))
$w.FindName('State').Text = 'No phone paired yet'; $w.FindName('Detail').Text = 'Pair your iPhone once. After that it connects by itself.'
$w.FindName('PairCard').Visibility = 'Visible'; $w.FindName('PairCode').Text = 'K7QF-9M2D-XWPA-3TRB'; $w.FindName('PairLeft').Text = 'Works for 4:51'
$c = $w.Content; $w.Content = $null
$b = New-Object Windows.Controls.Border; $b.Background = $w.Background; $b.Child = $c
[Windows.Documents.TextElement]::SetForeground($b, $w.Foreground); [Windows.Documents.TextElement]::SetFontFamily($b, $w.FontFamily); [Windows.Documents.TextElement]::SetFontSize($b, 14)
$b.Width = 424; $b.Measure((New-Object Windows.Size 424, 2000)); $b.Arrange((New-Object Windows.Rect $b.DesiredSize)); $b.UpdateLayout()
$r = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]($b.ActualWidth * 2)), ([int]($b.ActualHeight * 2)), 192, 192, ([Windows.Media.PixelFormats]::Pbgra32)
$r.Render($b); $e = New-Object Windows.Media.Imaging.PngBitmapEncoder; $e.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($r))
$f = [IO.File]::Create($Out); $e.Save($f); $f.Close()
