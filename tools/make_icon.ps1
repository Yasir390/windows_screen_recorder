# Draws the Kaptura icon (red rounded square with a white record symbol) and
# writes a multi-size app_icon.ico plus a 256px PNG for the installer.
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent $PSScriptRoot
$icoPath = Join-Path $root 'windows\runner\resources\app_icon.ico'
$pngPath = Join-Path $root 'installer\kaptura_256.png'
New-Item -ItemType Directory -Force (Split-Path $pngPath) | Out-Null

function New-IconPng([int]$size) {
  $bmp = New-Object System.Drawing.Bitmap $size, $size
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $g.Clear([System.Drawing.Color]::Transparent)
  $pad = [math]::Max(1, $size * 0.04)
  $s = $size - 2 * $pad
  $r = $s * 0.24
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $path.AddArc($pad, $pad, 2 * $r, 2 * $r, 180, 90)
  $path.AddArc($pad + $s - 2 * $r, $pad, 2 * $r, 2 * $r, 270, 90)
  $path.AddArc($pad + $s - 2 * $r, $pad + $s - 2 * $r, 2 * $r, 2 * $r, 0, 90)
  $path.AddArc($pad, $pad + $s - 2 * $r, 2 * $r, 2 * $r, 90, 90)
  $path.CloseFigure()
  $g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 229, 57, 53))), $path)
  $c = $size / 2
  $ring = $s * 0.30
  $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), ([math]::Max(1.2, $s * 0.075))
  $g.DrawEllipse($pen, $c - $ring, $c - $ring, 2 * $ring, 2 * $ring)
  $dot = $s * 0.16
  $g.FillEllipse([System.Drawing.Brushes]::White, $c - $dot, $c - $dot, 2 * $dot, 2 * $dot)
  $g.Dispose()
  $ms = New-Object System.IO.MemoryStream
  $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
  return , $ms.ToArray()
}

$sizes = 16, 24, 32, 48, 64, 128, 256
$images = @{}
foreach ($sz in $sizes) { $images[$sz] = New-IconPng $sz }
[IO.File]::WriteAllBytes($pngPath, $images[256])

$out = New-Object System.IO.MemoryStream
$w = New-Object System.IO.BinaryWriter $out
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
foreach ($sz in $sizes) {
  $b = if ($sz -ge 256) { 0 } else { $sz }
  $w.Write([byte]$b); $w.Write([byte]$b); $w.Write([byte]0); $w.Write([byte]0)
  $w.Write([uint16]1); $w.Write([uint16]32)
  $w.Write([uint32]$images[$sz].Length); $w.Write([uint32]$offset)
  $offset += $images[$sz].Length
}
foreach ($sz in $sizes) { $w.Write($images[$sz]) }
$w.Flush()
[IO.File]::WriteAllBytes($icoPath, $out.ToArray())
Write-Host "Wrote $icoPath and $pngPath"
