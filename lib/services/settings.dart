import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

enum CaptureMode { fullscreen, region, window }

enum VideoQuality { low, medium, high }

enum OutputResolution { original, p1080, p720 }

/// User preferences, persisted with shared_preferences.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  late SharedPreferences _prefs;

  String outputDir = '';
  int fps = 30;
  VideoQuality quality = VideoQuality.medium;
  OutputResolution resolution = OutputResolution.original;
  bool recordSystemAudio = true;
  bool recordMic = false;
  bool showCursor = true;
  bool countdown = true;
  bool forceSoftwareEncoder = false;
  CaptureMode mode = CaptureMode.fullscreen;
  ThemeMode themeMode = ThemeMode.system;

  static String get defaultOutputDir {
    final home = Platform.environment['USERPROFILE'] ?? Directory.current.path;
    return p.join(home, 'Videos', 'Kaptura');
  }

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    outputDir = _prefs.getString('outputDir') ?? defaultOutputDir;
    fps = _prefs.getInt('fps') ?? 30;
    quality = VideoQuality.values[_prefs.getInt('quality') ?? 1];
    resolution = OutputResolution.values[_prefs.getInt('resolution') ?? 0];
    recordSystemAudio = _prefs.getBool('recordSystemAudio') ?? true;
    recordMic = _prefs.getBool('recordMic') ?? false;
    showCursor = _prefs.getBool('showCursor') ?? true;
    countdown = _prefs.getBool('countdown') ?? true;
    forceSoftwareEncoder = _prefs.getBool('forceSoftwareEncoder') ?? false;
    mode = CaptureMode.values[_prefs.getInt('mode') ?? 0];
    themeMode = ThemeMode.values[_prefs.getInt('themeMode') ?? 0];
    await Directory(outputDir).create(recursive: true);
  }

  Future<void> update(void Function(AppSettings s) change) async {
    change(this);
    notifyListeners();
    await _prefs.setString('outputDir', outputDir);
    await _prefs.setInt('fps', fps);
    await _prefs.setInt('quality', quality.index);
    await _prefs.setInt('resolution', resolution.index);
    await _prefs.setBool('recordSystemAudio', recordSystemAudio);
    await _prefs.setBool('recordMic', recordMic);
    await _prefs.setBool('showCursor', showCursor);
    await _prefs.setBool('countdown', countdown);
    await _prefs.setBool('forceSoftwareEncoder', forceSoftwareEncoder);
    await _prefs.setInt('mode', mode.index);
    await _prefs.setInt('themeMode', themeMode.index);
  }

  /// Video bitrate in kbit/s for the chosen quality, scaled by frame rate.
  int get videoBitrateKbps {
    final base = switch (quality) {
      VideoQuality.low => 3000,
      VideoQuality.medium => 6000,
      VideoQuality.high => 12000,
    };
    return fps >= 60 ? (base * 1.5).round() : base;
  }
}
