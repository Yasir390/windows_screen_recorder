import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import '../services/ffmpeg.dart';
import '../widgets/recording_bar.dart' show formatDuration;

/// Plays a recording and exports a trimmed copy.
class TrimmerScreen extends StatefulWidget {
  const TrimmerScreen({super.key, required this.path});
  final String path;

  @override
  State<TrimmerScreen> createState() => _TrimmerScreenState();
}

class _TrimmerScreenState extends State<TrimmerScreen> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);
  final List<StreamSubscription<dynamic>> _subs = [];

  Duration _total = Duration.zero;
  Duration _pos = Duration.zero;
  bool _playing = false;
  RangeValues _range = const RangeValues(0, 0);
  bool _precise = false;
  bool _previewing = false;

  double? _exportProgress;

  double get _totalSec => _total.inMilliseconds / 1000;

  @override
  void initState() {
    super.initState();
    _subs.addAll([
      _player.stream.duration.listen((d) {
        if (d > Duration.zero && _total == Duration.zero) {
          setState(() {
            _total = d;
            _range = RangeValues(0, _totalSec);
          });
        }
      }),
      _player.stream.position.listen((d) {
        setState(() => _pos = d);
        if (_previewing && d.inMilliseconds / 1000 >= _range.end) {
          _previewing = false;
          _player.pause();
        }
      }),
      _player.stream.playing.listen((v) => setState(() => _playing = v)),
    ]);
    _player.open(Media(widget.path), play: false);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  Duration _sec(double s) => Duration(milliseconds: (s * 1000).round());

  void _seek(double s) => _player.seek(_sec(s.clamp(0, _totalSec)));

  void _setStart() {
    final s = _pos.inMilliseconds / 1000;
    if (s < _range.end - 0.2) {
      setState(() => _range = RangeValues(s, _range.end));
    }
  }

  void _setEnd() {
    final s = _pos.inMilliseconds / 1000;
    if (s > _range.start + 0.2) {
      setState(() => _range = RangeValues(_range.start, s));
    }
  }

  Future<void> _preview() async {
    await _player.seek(_sec(_range.start));
    _previewing = true;
    await _player.play();
  }

  String _uniqueOut() {
    final dir = p.dirname(widget.path);
    final base = p.basenameWithoutExtension(widget.path);
    var out = p.join(dir, '${base}_trim.mp4');
    var n = 2;
    while (File(out).existsSync()) {
      out = p.join(dir, '${base}_trim$n.mp4');
      n++;
    }
    return out;
  }

  Future<void> _export() async {
    await _player.pause();
    final start = _range.start;
    final end = _range.end;
    final len = end - start;
    final out = _uniqueOut();
    setState(() => _exportProgress = 0);
    try {
      final args = [
        '-ss',
        start.toStringAsFixed(3),
        '-to',
        end.toStringAsFixed(3),
        '-i',
        widget.path,
        '-map',
        '0',
      ];
      if (_precise) {
        final enc = await FFmpeg.bestEncoder();
        args.addAll([
          '-c:v',
          enc.name,
          '-pix_fmt',
          enc.pixFmt,
          ...enc.extraArgs,
          '-b:v',
          '8000k',
          '-c:a',
          'aac',
          '-b:a',
          '192k',
        ]);
      } else {
        args.addAll(['-c', 'copy', '-avoid_negative_ts', 'make_zero']);
      }
      args.addAll(['-movflags', '+faststart', out]);
      await FFmpeg.run(
        args,
        onTime: (t) {
          if (mounted && len > 0) {
            setState(
              () =>
                  _exportProgress = (t.inMilliseconds / 1000 / len).clamp(0, 1),
            );
          }
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved ${p.basename(out)}'),
          action: SnackBarAction(
            label: 'Show',
            onPressed: () => Process.run('explorer', ['/select,', out]),
          ),
        ),
      );
    } catch (e) {
      try {
        File(out).deleteSync();
      } catch (_) {}
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Export failed'),
          content: SelectableText(e.toString()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _exportProgress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = _total > Duration.zero;
    final exporting = _exportProgress != null;
    final selLen = _sec(_range.end - _range.start);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () =>
            _player.playOrPause(),
        const SingleActivator(LogicalKeyboardKey.keyI): _setStart,
        const SingleActivator(LogicalKeyboardKey.keyO): _setEnd,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _seek(_pos.inMilliseconds / 1000 - 5),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _seek(_pos.inMilliseconds / 1000 + 5),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            title: Text(p.basename(widget.path)),
            actions: [
              IconButton(
                tooltip: 'Show in folder',
                onPressed: () =>
                    Process.run('explorer', ['/select,', widget.path]),
                icon: const Icon(Icons.folder_open),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: Container(
                  color: Colors.black,
                  child: Video(
                    controller: _controller,
                    controls: NoVideoControls,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Row(
                  children: [
                    IconButton.filledTonal(
                      onPressed: ready ? () => _player.playOrPause() : null,
                      icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '${formatDuration(_pos)} / ${formatDuration(_total)}',
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: (_pos.inMilliseconds / 1000).clamp(
                          0,
                          _totalSec > 0 ? _totalSec : 1,
                        ),
                        max: _totalSec > 0 ? _totalSec : 1,
                        onChanged: ready ? _seek : null,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    Text('Trim', style: theme.textTheme.labelLarge),
                    Expanded(
                      child: RangeSlider(
                        values: _range,
                        max: _totalSec > 0 ? _totalSec : 1,
                        labels: RangeLabels(
                          formatDuration(_sec(_range.start)),
                          formatDuration(_sec(_range.end)),
                        ),
                        onChanged: ready && !exporting
                            ? (v) {
                                if (v.end - v.start < 0.2) return;
                                if (v.start != _range.start) _seek(v.start);
                                if (v.end != _range.end) _seek(v.end);
                                setState(() => _range = v);
                              }
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: ready && !exporting ? _setStart : null,
                      icon: const Icon(Icons.first_page),
                      label: const Text('Start here (I)'),
                    ),
                    OutlinedButton.icon(
                      onPressed: ready && !exporting ? _setEnd : null,
                      icon: const Icon(Icons.last_page),
                      label: const Text('End here (O)'),
                    ),
                    TextButton.icon(
                      onPressed: ready && !exporting ? _preview : null,
                      icon: const Icon(Icons.play_circle_outline),
                      label: const Text('Preview selection'),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '${formatDuration(_sec(_range.start))} → ${formatDuration(_sec(_range.end))}'
                      '  (${formatDuration(selLen)})',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(width: 12),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(
                          value: false,
                          label: Text('Fast'),
                          tooltip: 'Instant, no quality loss. Cuts at the nearest keyframe (≤2 s).',
                        ),
                        ButtonSegment(
                          value: true,
                          label: Text('Precise'),
                          tooltip: 'Frame-accurate cut. Re-encodes, so it takes longer.',
                        ),
                      ],
                      selected: {_precise},
                      onSelectionChanged: exporting
                          ? null
                          : (v) => setState(() => _precise = v.first),
                    ),
                    FilledButton.icon(
                      onPressed: ready && !exporting ? _export : null,
                      icon: exporting
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                value: _exportProgress,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.content_cut),
                      label: Text(
                        exporting
                            ? 'Exporting ${((_exportProgress ?? 0) * 100).round()}%'
                            : 'Export trimmed video',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
