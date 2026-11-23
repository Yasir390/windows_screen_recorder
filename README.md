# Kaptura

A free Windows screen recorder and video trimmer, built with Flutter. No watermark, no time limit.

## Features (v1)

- Record the full screen (main monitor), a dragged region, or one app window
- System sound and microphone (native WASAPI capture, mixed automatically)
- Pause / resume, 3-2-1 countdown, a small floating control bar that is hidden from the recording
- Global hotkeys: **Ctrl+Shift+R** start/stop, **Ctrl+Shift+P** pause/resume
- 30/60 FPS, Low/Medium/High quality, Original/1080p/720p
- Picks the GPU encoder automatically (NVIDIA NVENC, Intel Quick Sync, AMD AMF), with a software fallback
- Library with thumbnails, open folder, delete to Recycle Bin
- Trimmer: preview, I/O keys for start/end, **Fast** (no re-encode) or **Precise** (frame-accurate) export

## How it works

| Part | Tech |
|---|---|
| UI | Flutter (Material 3), `window_manager` |
| Screen capture + encoding | Bundled FFmpeg (LGPL): `ddagrab` (Desktop Duplication), `gdigrab` as fallback |
| System audio / mic | C++ in `windows/runner/audio_capture.cpp` (WASAPI loopback) |
| Window list, hotkeys, capture exclusion | C++ in `windows/runner/kaptura_native.cpp` on the `kaptura/native` channel |
| Video playback | `media_kit` |

Pausing closes the current segment. On stop, each segment is muxed with its audio and the segments are joined into one MP4.
Recordings are saved to `%USERPROFILE%\Videos\Kaptura` by default.

## Build

Requirements: Flutter 3.x and Visual Studio 2022 (or Build Tools) with the C++ desktop workload.

```powershell
powershell -ExecutionPolicy Bypass -File tools\get_ffmpeg.ps1   # first time only
flutter build windows --release
```

The app is in `build\windows\x64\runner\Release\` (copy the whole folder).

### Installer

Needs Inno Setup 6 (`winget install JRSoftware.InnoSetup`).

```powershell
powershell -ExecutionPolicy Bypass -File tools\build_installer.ps1
```

Creates `dist\Kaptura-Setup-<version>.exe` (version comes from `pubspec.yaml`). It installs per user without admin rights (all-users is optional), bundles the Visual C++ runtime, adds Start menu and optional desktop shortcuts, and uninstalls cleanly. Recordings in `Videos\Kaptura` are never removed.

The icon is drawn by `tools\make_icon.ps1`.

`kaptura.exe --selftest` records 5 seconds with one pause and writes `selftest.txt` into the output folder.

## Known limits

- Only the main monitor can be recorded for now
- Window mode records the window's position at the start; moving the window during recording is not followed
