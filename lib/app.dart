import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'screens/library_screen.dart';
import 'screens/record_screen.dart';
import 'screens/region_selector.dart';
import 'screens/settings_screen.dart';
import 'screens/trimmer_screen.dart';
import 'services/ffmpeg.dart';
import 'services/native.dart';
import 'services/recorder.dart';
import 'services/settings.dart';
import 'services/window_modes.dart';
import 'widgets/recording_bar.dart';

const _seed = Color(0xFFE53935);

final _navKey = GlobalKey<NavigatorState>();
final _messengerKey = GlobalKey<ScaffoldMessengerState>();

class KapturaApp extends StatelessWidget {
  const KapturaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings.instance,
      builder: (context, _) => MaterialApp(
        title: 'Kaptura',
        navigatorKey: _navKey,
        scaffoldMessengerKey: _messengerKey,
        debugShowCheckedModeBanner: false,
        themeMode: AppSettings.instance.themeMode,
        theme: ThemeData(
          colorSchemeSeed: _seed,
          brightness: Brightness.light,
          useMaterial3: true,
        ),
        darkTheme: ThemeData(
          colorSchemeSeed: _seed,
          brightness: Brightness.dark,
          useMaterial3: true,
        ),
        home: const HomeShell(),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final _selectedWindow = ValueNotifier<WindowInfo?>(null);
  final _libraryRefresh = ValueNotifier<int>(0);
  late final StreamSubscription<HotkeyAction> _hotkeySub;
  int _tab = 0;
  bool _barMode = false;
  bool _ffmpegOk = true;

  Recorder get _rec => Recorder.instance;

  @override
  void initState() {
    super.initState();
    _hotkeySub = Native.hotkeys.listen(_onHotkey);
    FFmpeg.isAvailable().then((ok) {
      if (mounted) setState(() => _ffmpegOk = ok);
    });
  }

  @override
  void dispose() {
    _hotkeySub.cancel();
    super.dispose();
  }

  void _onHotkey(HotkeyAction a) {
    switch (a) {
      case HotkeyAction.toggleRecord:
        if (_rec.isActive) {
          _stop();
        } else {
          _record();
        }
      case HotkeyAction.togglePause:
        _rec.togglePause();
    }
  }

  void _toast(String msg, {SnackBarAction? action}) {
    _messengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), action: action));
  }

  Future<void> _showError(String title, String msg) async {
    final ctx = _navKey.currentContext;
    if (ctx == null) return;
    await showDialog<void>(
      context: ctx,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: SelectableText(msg)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _record() async {
    if (_rec.isActive || _barMode) return;
    final s = AppSettings.instance;
    CaptureTarget target;
    int? focusId;

    switch (s.mode) {
      case CaptureMode.fullscreen:
        target = const CaptureTarget.fullscreen();
      case CaptureMode.region:
        final ctx = _navKey.currentContext;
        if (ctx == null) return;
        final rect = await pickScreenRegion(ctx);
        if (rect == null) return;
        target = CaptureTarget.region(rect);
      case CaptureMode.window:
        final sel = _selectedWindow.value;
        if (sel == null) {
          _toast('Pick a window to record first.');
          setState(() => _tab = 0);
          return;
        }
        // Re-read the window position right before recording.
        final fresh = (await Native.listWindows()).where((w) => w.id == sel.id);
        if (fresh.isEmpty) {
          _toast('That window is closed or minimized. Refresh the list.');
          return;
        }
        target = CaptureTarget.window(fresh.first.rect, fresh.first.title);
        focusId = sel.id;
    }

    setState(() => _barMode = true);
    await WindowModes.enterRecordingBar();
    if (focusId != null) await Native.focusWindow(focusId);
    final ok = await _rec.start(target);
    if (!ok) {
      await WindowModes.exitRecordingBar();
      setState(() => _barMode = false);
      if (_rec.lastError != null) {
        await _showError('Could not start recording', _rec.lastError!);
      }
      return;
    }
  }

  Future<void> _stop() async {
    if (!_rec.isActive) return;
    final warnings = List<String>.of(_rec.warnings);
    final out = await _rec.stop();
    await WindowModes.exitRecordingBar();
    setState(() {
      _barMode = false;
      _tab = 1;
    });
    _libraryRefresh.value++;
    if (out != null) {
      _toast(
        'Saved ${p.basename(out)}'
        '${warnings.isEmpty ? '' : '  •  ${warnings.join('  •  ')}'}',
        action: SnackBarAction(
          label: 'Trim',
          onPressed: () => _navKey.currentState?.push(
            MaterialPageRoute<void>(builder: (_) => TrimmerScreen(path: out)),
          ),
        ),
      );
    } else if (_rec.lastError != null) {
      await _showError('Recording problem', _rec.lastError!);
    }
  }

  @override
  Widget build(BuildContext context) {
    // While recording, the whole window is the small floating bar.
    if (_barMode) {
      return RecordingBar(onStop: _stop);
    }
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            labelType: NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Column(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: _seed,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.radio_button_checked,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Kaptura',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ],
              ),
            ),
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.videocam_outlined),
                selectedIcon: Icon(Icons.videocam),
                label: Text('Record'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.video_library_outlined),
                selectedIcon: Icon(Icons.video_library),
                label: Text('Library'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: Text('Settings'),
              ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Column(
              children: [
                if (!_ffmpegOk)
                  MaterialBanner(
                    content: Text(
                      'ffmpeg.exe was not found next to the app '
                      '(${p.dirname(Platform.resolvedExecutable)}\\ffmpeg). '
                      'Recording will not work.',
                    ),
                    actions: const [SizedBox.shrink()],
                  ),
                Expanded(
                  child: IndexedStack(
                    index: _tab,
                    children: [
                      RecordScreen(
                        selectedWindow: _selectedWindow,
                        onRecord: _record,
                      ),
                      LibraryScreen(refresh: _libraryRefresh),
                      const SettingsScreen(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
