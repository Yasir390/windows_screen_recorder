# Downloads the LGPL FFmpeg build that Kaptura bundles into third_party/ffmpeg.
# Run once after cloning:  powershell -ExecutionPolicy Bypass -File tools\get_ffmpeg.ps1
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $root 'third_party\ffmpeg'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('kaptura_ffmpeg_' + [Guid]::NewGuid())
New-Item -ItemType Directory -Force $dest, $tmp | Out-Null
$url = 'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-lgpl.zip'
Write-Host "Downloading $url"
Invoke-WebRequest -Uri $url -OutFile (Join-Path $tmp 'ffmpeg.zip') -UseBasicParsing
Expand-Archive (Join-Path $tmp 'ffmpeg.zip') -DestinationPath (Join-Path $tmp 'x')
Get-ChildItem (Join-Path $tmp 'x') -Recurse -Include ffmpeg.exe, LICENSE.txt |
  ForEach-Object { Copy-Item $_.FullName $dest -Force }
Remove-Item -Recurse -Force $tmp
Write-Host "FFmpeg ready in $dest"
