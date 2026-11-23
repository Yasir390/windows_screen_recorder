import 'package:flutter/material.dart';

import '../services/ffmpeg.dart';
import '../services/native.dart';
import '../services/settings.dart';

/// Home screen: choose what to record, audio sources and quality.
class RecordScreen extends StatefulWidget {
  const RecordScreen({
    super.key,
    required this.selectedWindow,
    required this.onRecord,
  });

  final ValueNotifier<WindowInfo?> selectedWindow;
  final VoidCallback onRecord;

  @override
  State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  List<WindowInfo> _windows = [];
  bool _loadingWindows = false;

  AppSettings get s => AppSettings.instance;

  @override
  void initState() {
    super.initState();
    if (s.mode == CaptureMode.window) _refreshWindows();
  }

  Future<void> _refreshWindows() async {
    setState(() => _loadingWindows = true);
    final list = await Native.listWindows();
    if (!mounted) return;
    setState(() {
      _windows = list;
      _loadingWindows = false;
      final sel = widget.selectedWindow.value;
      if (sel == null || !list.any((w) => w.id == sel.id)) {
        widget.selectedWindow.value = list.isEmpty ? null : list.first;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(32, 28, 32, 32),
        children: [
          Text('New recording', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(
            'Free, no watermark, no time limit.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          _sectionTitle(context, 'What to record'),
          Row(
            children: [
              _ModeCard(
                icon: Icons.desktop_windows_outlined,
                title: 'Full screen',
                subtitle: 'Main monitor',
                selected: s.mode == CaptureMode.fullscreen,
                onTap: () => s.update((x) => x.mode = CaptureMode.fullscreen),
              ),
              const SizedBox(width: 12),
              _ModeCard(
                icon: Icons.crop_free,
                title: 'Region',
                subtitle: 'Drag to select an area',
                selected: s.mode == CaptureMode.region,
                onTap: () => s.update((x) => x.mode = CaptureMode.region),
              ),
              const SizedBox(width: 12),
              _ModeCard(
                icon: Icons.web_asset,
                title: 'Window',
                subtitle: 'One app window',
                selected: s.mode == CaptureMode.window,
                onTap: () {
                  s.update((x) => x.mode = CaptureMode.window);
                  _refreshWindows();
                },
              ),
            ],
          ),
          if (s.mode == CaptureMode.window) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ValueListenableBuilder(
                    valueListenable: widget.selectedWindow,
                    builder: (context, sel, _) => DropdownButtonFormField<int>(
                      initialValue: _windows.any((w) => w.id == sel?.id)
                          ? sel!.id
                          : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Window',
                        border: OutlineInputBorder(),
                      ),
                      hint: Text(
                        _loadingWindows ? 'Loading…' : 'No windows found',
                      ),
                      items: [
                        for (final w in _windows)
                          DropdownMenuItem(
                            value: w.id,
                            child: Text(
                              '${w.title}  (${w.rect.width.toInt()}×${w.rect.height.toInt()})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) => widget.selectedWindow.value = _windows
                          .firstWhere((w) => w.id == id),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.outlined(
                  tooltip: 'Refresh list',
                  onPressed: _refreshWindows,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'The window is brought to the front and its current position is recorded. '
                'Don\'t move it while recording.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
          const SizedBox(height: 24),
          _sectionTitle(context, 'Audio'),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.volume_up_outlined),
                  title: const Text('System sound'),
                  subtitle: const Text('Everything your PC plays'),
                  value: s.recordSystemAudio,
                  onChanged: (v) => s.update((x) => x.recordSystemAudio = v),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.mic_none),
                  title: const Text('Microphone'),
                  subtitle: const Text('Default Windows microphone'),
                  value: s.recordMic,
                  onChanged: (v) => s.update((x) => x.recordMic = v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          _sectionTitle(context, 'Video'),
          Wrap(
            spacing: 24,
            runSpacing: 12,
            children: [
              _Labeled(
                label: 'Frame rate',
                child: SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 30, label: Text('30 FPS')),
                    ButtonSegment(value: 60, label: Text('60 FPS')),
                  ],
                  selected: {s.fps},
                  onSelectionChanged: (v) => s.update((x) => x.fps = v.first),
                ),
              ),
              _Labeled(
                label: 'Quality',
                child: SegmentedButton<VideoQuality>(
                  segments: const [
                    ButtonSegment(value: VideoQuality.low, label: Text('Low')),
                    ButtonSegment(
                      value: VideoQuality.medium,
                      label: Text('Medium'),
                    ),
                    ButtonSegment(
                      value: VideoQuality.high,
                      label: Text('High'),
                    ),
                  ],
                  selected: {s.quality},
                  onSelectionChanged: (v) =>
                      s.update((x) => x.quality = v.first),
                ),
              ),
              _Labeled(
                label: 'Resolution',
                child: SegmentedButton<OutputResolution>(
                  segments: const [
                    ButtonSegment(
                      value: OutputResolution.original,
                      label: Text('Original'),
                    ),
                    ButtonSegment(
                      value: OutputResolution.p1080,
                      label: Text('1080p'),
                    ),
                    ButtonSegment(
                      value: OutputResolution.p720,
                      label: Text('720p'),
                    ),
                  ],
                  selected: {s.resolution},
                  onSelectionChanged: (v) =>
                      s.update((x) => x.resolution = v.first),
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          Row(
            children: [
              SizedBox(
                height: 56,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.red.shade600,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    textStyle: theme.textTheme.titleMedium,
                  ),
                  onPressed:
                      s.mode == CaptureMode.window &&
                          widget.selectedWindow.value == null
                      ? null
                      : widget.onRecord,
                  icon: const Icon(Icons.fiber_manual_record),
                  label: Text(
                    s.mode == CaptureMode.region
                        ? 'Select area & record'
                        : 'Start recording',
                  ),
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Text(
                  'Ctrl+Shift+R  start / stop      Ctrl+Shift+P  pause / resume',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          FutureBuilder<VideoEncoder>(
            future: FFmpeg.bestEncoder(),
            builder: (context, snap) => Row(
              children: [
                Icon(
                  Icons.memory,
                  size: 16,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text(
                  !snap.hasData
                      ? 'Detecting best video encoder…'
                      : s.forceSoftwareEncoder
                      ? 'Encoder: ${VideoEncoder.software.label} (forced in Settings)'
                      : 'Encoder: ${snap.data!.label}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String t) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(t, style: Theme.of(context).textTheme.titleMedium),
  );
}

class _Labeled extends StatelessWidget {
  const _Labeled({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 6),
      child,
    ],
  );
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Material(
        color: selected ? scheme.primaryContainer : scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  icon,
                  size: 30,
                  color: selected
                      ? scheme.onPrimaryContainer
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
