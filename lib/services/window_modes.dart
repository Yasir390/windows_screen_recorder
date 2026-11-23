
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

import 'native.dart';

/// Switches the app window between its normal layout, the small floating
/// recording bar, and a fullscreen overlay used for region selection.
class WindowModes {
  WindowModes._();

  static const Size normalMinSize = Size(860, 600);
  static const Size barSize = Size(400, 60);
  static Rect? _savedBounds;

  static double get _dpr =>
      WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio;

  static Future<void> _save() async {
    _savedBounds ??= await windowManager.getBounds();
  }

  static Future<void> _restore() async {
    final b = _savedBounds;
    _savedBounds = null;
    await Native.setExcludeFromCapture(false);
    await windowManager.setAlwaysOnTop(false);
    await windowManager.setTitleBarStyle(TitleBarStyle.normal);
    await windowManager.setResizable(true);
    await windowManager.setMinimumSize(normalMinSize);
    if (b != null) await windowManager.setBounds(b);
    await windowManager.show();
    await windowManager.focus();
  }

  /// Small always-on-top bar at the top of the primary screen, hidden from
  /// the recording itself.
  static Future<void> enterRecordingBar() async {
    await _save();
    final screen = await Native.screenSize();
    final screenW = screen.width / _dpr;
    await Native.setExcludeFromCapture(true);
    await windowManager.setTitleBarStyle(
      TitleBarStyle.hidden,
      windowButtonVisibility: false,
    );
    await windowManager.setMinimumSize(const Size(100, 40));
    await windowManager.setResizable(false);
    await windowManager.setBounds(
      Rect.fromLTWH(
        (screenW - barSize.width) / 2,
        12,
        barSize.width,
        barSize.height,
      ),
    );
    await windowManager.setAlwaysOnTop(true);
    await windowManager.show();
  }

  static Future<void> exitRecordingBar() => _restore();

  static Future<void> enterRegionOverlay() async {
    await _save();
    await windowManager.setTitleBarStyle(
      TitleBarStyle.hidden,
      windowButtonVisibility: false,
    );
    await windowManager.setPosition(Offset.zero); // primary monitor
    await windowManager.setAlwaysOnTop(true);
    await windowManager.setFullScreen(true);
    await windowManager.show();
    await windowManager.focus();
  }

  static Future<void> exitRegionOverlay() async {
    await windowManager.setFullScreen(false);
    await _restore();
  }
}
