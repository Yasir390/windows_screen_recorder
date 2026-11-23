import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'services/ffmpeg.dart';
import 'services/native.dart';
import 'services/recorder.dart';
import 'services/settings.dart';
import 'services/window_modes.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await windowManager.ensureInitialized();
  await AppSettings.instance.load();
  await Native.init();
  unawaited(FFmpeg.bestEncoder()); // warm up GPU encoder detection

  const options = WindowOptions(
    size: Size(1100, 740),
    minimumSize: WindowModes.normalMinSize,
    center: true,
    title: 'Kaptura',
  );
  unawaited(
    windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    }),
  );

  runApp(const KapturaApp());

  if (args.contains('--selftest')) unawaited(_selfTest());
}

/// `kaptura.exe --selftest`: records 5 s of the screen with system audio,
/// including one pause, writes a report to selftest.txt and exits.
Future<void> _selfTest() async {
  final s = AppSettings.instance;
  final report = StringBuffer();
  final rec = Recorder.instance;
  s
    ..countdown = false
    ..recordSystemAudio = true
    ..recordMic = false;
  try {
    report.writeln('encoder: ${(await FFmpeg.bestEncoder()).name}');
    final ok = await rec.start(const CaptureTarget.fullscreen());
    report.writeln('start: $ok ${rec.lastError ?? ''}');
    await Future<void>.delayed(const Duration(seconds: 3));
    await rec.pause();
    await Future<void>.delayed(const Duration(seconds: 1));
    await rec.resume();
    await Future<void>.delayed(const Duration(seconds: 2));
    final out = await rec.stop();
    report.writeln('warnings: ${rec.warnings}');
    report.writeln('output: $out');
    report.writeln('error: ${rec.lastError}');
    if (out != null) report.writeln('duration: ${await FFmpeg.duration(out)}');
  } catch (e, st) {
    report.writeln('exception: $e\n$st');
  }
  await File(p.join(s.outputDir, 'selftest.txt')).writeAsString(report.toString());
  exit(0);
}

//Porer version build korte: pubspec.yaml-e version bariye ei command chalao:
//!powershell -ExecutionPolicy Bypass -File tools\build_installer.ps1