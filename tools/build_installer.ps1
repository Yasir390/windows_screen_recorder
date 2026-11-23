# Builds the release app and packages it into dist\Kaptura-Setup-<version>.exe.
# Usage: powershell -ExecutionPolicy Bypass -File tools\build_installer.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$version = ((Select-String -Path pubspec.yaml -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value)
Write-Host "Kaptura $version"

if (-not (Test-Path third_party\ffmpeg\ffmpeg.exe)) {
  & powershell -ExecutionPolicy Bypass -File tools\get_ffmpeg.ps1
}

flutter build windows --release
if ($LASTEXITCODE -ne 0) { throw 'flutter build failed' }
$release = Join-Path $root 'build\windows\x64\runner\Release'

# Ship the Visual C++ runtime next to the exe so the app starts on PCs
# without the VC++ redistributable installed.
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
  Copy-Item (Join-Path $env:WINDIR "System32\$dll") $release -Force
}

$iscc = @(
  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 not found. Install it: winget install JRSoftware.InnoSetup' }

& $iscc /Qp "/DAppVersion=$version" "/DSourceDir=$release" installer\kaptura.iss
if ($LASTEXITCODE -ne 0) { throw 'ISCC failed' }
Get-Item "dist\Kaptura-Setup-$version.exe" | Select-Object FullName, @{n = 'MB'; e = { [math]::Round($_.Length / 1MB, 1) } }
