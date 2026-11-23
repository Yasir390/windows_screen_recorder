import 'dart:async';

import 'package:flutter/services.dart';

/// A visible top-level window that can be recorded.
class WindowInfo {
  WindowInfo({required this.id, required this.title, required this.rect});

  final int id;
  final String title;

  /// Physical-pixel rectangle on the primary monitor.
  final Rect rect;
}

class AudioStartResult {
  AudioStartResult(this.system, this.mic, this.systemError, this.micError);
  final bool system;
  final bool mic;
  final String systemError;
  final String micError;
}

enum HotkeyAction { toggleRecord, togglePause }

/// Bridge to the C++ code in windows/runner/kaptura_native.cpp.
class Native {
  Native._();

  static const _channel = MethodChannel('kaptura/native');
  static final _hotkeys = StreamController<HotkeyAction>.broadcast();

  /// Global hotkey presses (Ctrl+Shift+R / Ctrl+Shift+P).
  static Stream<HotkeyAction> get hotkeys => _hotkeys.stream;

  static Future<void> init() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onHotkey') {
        final id = call.arguments as int;
        _hotkeys.add(
          id == 2 ? HotkeyAction.togglePause : HotkeyAction.toggleRecord,
        );
      }
    });
    await _channel.invokeMethod('registerHotkeys');
  }

  /// Primary monitor size in physical pixels.
  static Future<Size> screenSize() async {
    final m = await _channel.invokeMapMethod<String, dynamic>('getScreen');
    return Size(
      (m!['width'] as int).toDouble(),
      (m['height'] as int).toDouble(),
    );
  }

  static Future<List<WindowInfo>> listWindows() async {
    final list = await _channel.invokeListMethod<dynamic>('listWindows') ?? [];
    return list.map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      return WindowInfo(
        id: m['id'] as int,
        title: m['title'] as String,
        rect: Rect.fromLTWH(
          (m['x'] as int).toDouble(),
          (m['y'] as int).toDouble(),
          (m['width'] as int).toDouble(),
          (m['height'] as int).toDouble(),
        ),
      );
    }).toList();
  }

  static Future<void> focusWindow(int id) =>
      _channel.invokeMethod('focusWindow', {'id': id});

  /// Hides our own window from screen capture (Windows 10 2004+).
  static Future<bool> setExcludeFromCapture(bool exclude) async =>
      await _channel.invokeMethod<bool>('setExcludeFromCapture', {
        'exclude': exclude,
      }) ??
      false;

  static Future<AudioStartResult> startAudio({
    required bool system,
    required String systemPath,
    required bool mic,
    required String micPath,
  }) async {
    final m = await _channel.invokeMapMethod<String, dynamic>('startAudio', {
      'system': system,
      'systemPath': systemPath,
      'mic': mic,
      'micPath': micPath,
    });
    return AudioStartResult(
      m!['system'] as bool,
      m['mic'] as bool,
      m['systemError'] as String,
      m['micError'] as String,
    );
  }

  static Future<void> stopAudio() => _channel.invokeMethod('stopAudio');

  static Future<bool> moveToRecycleBin(String path) async =>
      await _channel.invokeMethod<bool>('moveToRecycleBin', {'path': path}) ??
      false;
}
