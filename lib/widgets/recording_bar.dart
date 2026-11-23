import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../services/recorder.dart';

String formatDuration(Duration d) {
  String two(int v) => v.toString().padLeft(2, '0');
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// The compact always-on-top window shown while recording.
class RecordingBar extends StatelessWidget {
  const RecordingBar({super.key, required this.onStop});
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final rec = Recorder.instance;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      child: ListenableBuilder(
        listenable: rec,
        builder: (context, _) {
          final Widget content = switch (rec.state) {
            RecState.countdown => Row(
              children: [
                const SizedBox(width: 16),
                Text(
                  'Recording starts in ${rec.countdownValue}…',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Spacer(),
                TextButton(onPressed: onStop, child: const Text('Cancel')),
                const SizedBox(width: 8),
              ],
            ),
            RecState.saving => const Row(
              children: [
                SizedBox(width: 16),
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 12),
                Text('Saving video…'),
              ],
            ),
            _ => Row(
              children: [
                const SizedBox(width: 14),
                _Dot(paused: rec.state == RecState.paused),
                const SizedBox(width: 10),
                Text(
                  formatDuration(rec.elapsed),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (rec.state == RecState.paused) ...[
                  const SizedBox(width: 8),
                  Text(
                    'Paused',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
                const Spacer(),
                IconButton(
                  tooltip: rec.state == RecState.paused
                      ? 'Resume (Ctrl+Shift+P)'
                      : 'Pause (Ctrl+Shift+P)',
                  onPressed: rec.busy ? null : rec.togglePause,
                  icon: Icon(
                    rec.state == RecState.paused
                        ? Icons.play_arrow_rounded
                        : Icons.pause_rounded,
                  ),
                ),
                const SizedBox(width: 4),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.red.shade600,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: rec.busy ? null : onStop,
                  icon: const Icon(Icons.stop_rounded),
                  label: const Text('Stop'),
                ),
                const SizedBox(width: 10),
              ],
            ),
          };
          return DragToMoveArea(child: SizedBox.expand(child: content));
        },
      ),
    );
  }
}

class _Dot extends StatefulWidget {
  const _Dot({required this.paused});
  final bool paused;

  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.paused) {
      return const Icon(
        Icons.pause_circle_filled,
        color: Colors.amber,
        size: 16,
      );
    }
    return FadeTransition(
      opacity: Tween(begin: 0.35, end: 1.0).animate(_c),
      child: const Icon(Icons.circle, color: Colors.red, size: 14),
    );
  }
}
