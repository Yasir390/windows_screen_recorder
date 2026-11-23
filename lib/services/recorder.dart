import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'ffmpeg.dart';
import 'native.dart';
import 'settings.dart';

enum RecState { idle, countdown, recording, paused, saving }

/// What to record. [rect] is in physical pixels on the primary monitor;
/// null means the whole primary monitor.
class CaptureTarget {
  const CaptureTarget.fullscreen() : rect = null, label = 'Full screen';
  const CaptureTarget.region(this.rect) : label = 'Region';
  const CaptureTarget.window(this.rect, this.label);

  final Rect? rect;
  final String label;
}

class _Segment {
  _Segment(this.video, this.systemWav, this.micWav);
  final String video;
  final String systemWav;
  final String micWav;
  bool hasSystem = false;
  bool hasMic = false;
}

/// Records the screen with FFmpeg (Desktop Duplication, GDI fallback) and
/// audio with native WASAPI capture. Pausing closes the current segment;
/// on stop all segments are muxed with their audio and joined.
class Recorder extends ChangeNotifier {
  Recorder._();
  static final Recorder instance = Recorder._();

  RecState state = RecState.idle;
  int countdownValue = 0;
  String? lastError;
  final List<String> warnings = [];
  VideoEncoder? encoder;

  final _watch = Stopwatch();
  Timer? _ticker;
  bool _busy = false;
  bool _useGdi = false;
  CaptureTarget? _target;
  Directory? _session;
  final List<_Segment> _segments = [];
  Process? _proc;
  final StringBuffer _ffLog = StringBuffer();

  Duration get elapsed => _watch.elapsed;
  bool get isActive => state != RecState.idle;
  bool get busy => _busy;

  AppSettings get _s => AppSettings.instance;

  /// Starts a recording (after an optional 3-2-1 countdown).
  /// Returns false if it could not start; see [lastError].
  Future<bool> start(CaptureTarget target) async {
    if (state != RecState.idle || _busy) return false;
    lastError = null;
    warnings.clear();
    _target = target;

    if (_s.countdown) {
      state = RecState.countdown;
      for (var i = 3; i > 0; i--) {
        countdownValue = i;
        notifyListeners();
        await Future<void>.delayed(const Duration(seconds: 1));
        if (state != RecState.countdown) return false; // cancelled
      }
    }

    _busy = true;
    state = RecState.recording;
    notifyListeners();
    try {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      _session = Directory(p.join(_s.outputDir, '.kaptura_tmp', '$stamp'))
        ..createSync(recursive: true);
      _segments.clear();
      _useGdi = false;
      encoder = _s.forceSoftwareEncoder
          ? VideoEncoder.software
          : await FFmpeg.bestEncoder();
      await _startSegment();
      _watch
        ..reset()
        ..start();
      _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (state == RecState.recording) notifyListeners();
      });
      return true;
    } catch (e) {
      lastError = e.toString();
      await _cleanup(deleteSession: true);
      state = RecState.idle;
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void cancelCountdown() {
    if (state == RecState.countdown) {
      state = RecState.idle;
      notifyListeners();
    }
  }

  Future<void> togglePause() async {
    if (state == RecState.recording) {
      await pause();
    } else if (state == RecState.paused) {
      await resume();
    }
  }

  Future<void> pause() async {
    if (state != RecState.recording || _busy) return;
    _busy = true;
    _watch.stop();
    state = RecState.paused;
    notifyListeners();
    await _stopSegment();
    _busy = false;
    notifyListeners();
  }

  Future<void> resume() async {
    if (state != RecState.paused || _busy) return;
    _busy = true;
    notifyListeners();
    try {
      await _startSegment();
      state = RecState.recording;
      _watch.start();
    } catch (e) {
      lastError = e.toString();
    }
    _busy = false;
    notifyListeners();
  }

  /// Stops and saves. Returns the final MP4 path, or null on failure.
  Future<String?> stop() async {
    if (state == RecState.countdown) {
      cancelCountdown();
      return null;
    }
    if ((state != RecState.recording && state != RecState.paused) || _busy) {
      return null;
    }
    _busy = true;
    _watch.stop();
    _ticker?.cancel();
    state = RecState.saving;
    notifyListeners();
    await _stopSegment();

    String? out;
    try {
      out = await _finalize();
      await _cleanup(deleteSession: true);
    } catch (e) {
      lastError =
          'Could not save the video. Raw files are kept in '
          '${_session?.path}\n$e';
      await _cleanup(deleteSession: false);
    }
    state = RecState.idle;
    _busy = false;
    notifyListeners();
    return out;
  }

  // ---------------------------------------------------------------------------

  Future<void> _startSegment() async {
    final dir = _session!.path;
    final i = _segments.length;
    final seg = _Segment(
      p.join(dir, 'seg_$i.mkv'),
      p.join(dir, 'seg_${i}_system.wav'),
      p.join(dir, 'seg_${i}_mic.wav'),
    );

    var proc = await _launch(seg.video, gdi: _useGdi);
    if (proc == null && !_useGdi) {
      _useGdi = true; // Desktop Duplication unavailable (e.g. RDP); use GDI.
      proc = await _launch(seg.video, gdi: true);
    }
    if (proc == null && encoder!.isHardware) {
      encoder = VideoEncoder.software; // GPU encoder rejected the input.
      proc = await _launch(seg.video, gdi: _useGdi);
    }
    if (proc == null) {
      throw Exception('Screen capture failed to start.\n${_tail(_ffLog)}');
    }
    _proc = proc;

    if (_s.recordSystemAudio || _s.recordMic) {
      final r = await Native.startAudio(
        system: _s.recordSystemAudio,
        systemPath: seg.systemWav,
        mic: _s.recordMic,
        micPath: seg.micWav,
      );
      seg.hasSystem = r.system;
      seg.hasMic = r.mic;
      if (_s.recordSystemAudio && !r.system && i == 0) {
        warnings.add('System audio unavailable: ${r.systemError}');
      }
      if (_s.recordMic && !r.mic && i == 0) {
        warnings.add('Microphone unavailable: ${r.micError}');
      }
    }
    _segments.add(seg);
  }

  /// Launches ffmpeg and waits until it is actually capturing.
  Future<Process?> _launch(String out, {required bool gdi}) async {
    final screen = await Native.screenSize();
    var rect = _target?.rect;
    if (rect != null) {
      // Clamp to the monitor and make the size even (H.264 requirement).
      rect = rect.intersect(Offset.zero & screen);
      final w = (rect.width.floor() ~/ 2) * 2;
      final h = (rect.height.floor() ~/ 2) * 2;
      if (w < 16 || h < 16) throw Exception('Selected area is too small.');
      rect = Rect.fromLTWH(
        rect.left.floorToDouble(),
        rect.top.floorToDouble(),
        w.toDouble(),
        h.toDouble(),
      );
    }
    final srcHeight = rect?.height ?? screen.height;
    final fps = _s.fps;
    final cursor = _s.showCursor ? 1 : 0;

    final input = <String>[];
    if (gdi) {
      input.addAll([
        '-f',
        'gdigrab',
        '-framerate',
        '$fps',
        '-draw_mouse',
        '$cursor',
      ]);
      if (rect != null) {
        input.addAll([
          '-offset_x',
          '${rect.left.toInt()}',
          '-offset_y',
          '${rect.top.toInt()}',
          '-video_size',
          '${rect.width.toInt()}x${rect.height.toInt()}',
        ]);
      }
      input.addAll(['-i', 'desktop']);
    } else {
      var dda = 'ddagrab=output_idx=0:framerate=$fps:draw_mouse=$cursor';
      if (rect != null) {
        dda +=
            ':video_size=${rect.width.toInt()}x${rect.height.toInt()}'
            ':offset_x=${rect.left.toInt()}:offset_y=${rect.top.toInt()}';
      }
      input.addAll(['-f', 'lavfi', '-i', '$dda,hwdownload,format=bgra']);
    }

    final maxH = switch (_s.resolution) {
      OutputResolution.original => 100000,
      OutputResolution.p1080 => 1080,
      OutputResolution.p720 => 720,
    };
    final enc = encoder!;
    final filters = [
      if (srcHeight > maxH) 'scale=-2:$maxH',
      'format=${enc.pixFmt}',
    ];
    final kbps = _s.videoBitrateKbps;

    final args = [
      '-hide_banner',
      '-y',
      ...input,
      '-vf',
      filters.join(','),
      '-c:v',
      enc.name,
      ...enc.extraArgs,
      '-b:v',
      '${kbps}k',
      '-maxrate',
      '${(kbps * 1.5).round()}k',
      '-bufsize',
      '${kbps * 2}k',
      '-g',
      '${fps * 2}',
      '-fps_mode',
      'cfr',
      '-r',
      '$fps',
      out,
    ];

    _ffLog.clear();
    final proc = await Process.start(FFmpeg.path, args);
    unawaited(proc.stdout.drain<void>());
    final ready = Completer<bool>();
    proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen((s) {
      if (_ffLog.length < 30000) _ffLog.write(s);
      if (!ready.isCompleted &&
          (s.contains('frame=') || s.contains('Press [q]'))) {
        ready.complete(true);
      }
    });
    unawaited(
      proc.exitCode.then((_) {
        if (!ready.isCompleted) ready.complete(false);
      }),
    );
    final ok = await ready.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => false,
    );
    if (!ok) {
      proc.kill();
      return null;
    }
    // ddagrab can still fail right after initialising; give it a moment.
    final early = await proc.exitCode.timeout(
      const Duration(milliseconds: 400),
      onTimeout: () => -999,
    );
    return early == -999 ? proc : null;
  }

  Future<void> _stopSegment() async {
    final proc = _proc;
    _proc = null;
    final audio = Native.stopAudio();
    if (proc != null) {
      try {
        proc.stdin.write('q');
        await proc.stdin.flush();
      } catch (_) {}
      await proc.exitCode.timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          proc.kill();
          return -1;
        },
      );
    }
    await audio;
  }

  static bool _usable(String path, int minBytes) {
    final f = File(path);
    return f.existsSync() && f.lengthSync() > minBytes;
  }

  Future<String> _finalize() async {
    final dir = _session!.path;
    final segs = _segments.where((s) => _usable(s.video, 1024)).toList();
    if (segs.isEmpty) {
      throw Exception('Nothing was recorded.\n${_tail(_ffLog)}');
    }

    final wantAudio = segs.any((s) => s.hasSystem || s.hasMic);
    final parts = <String>[];
    for (var i = 0; i < segs.length; i++) {
      final s = segs[i];
      final part = p.join(dir, 'part_$i.mp4');
      final audios = [
        if (s.hasSystem && _usable(s.systemWav, 4096)) s.systemWav,
        if (s.hasMic && _usable(s.micWav, 4096)) s.micWav,
      ];
      final args = ['-i', s.video];
      for (final a in audios) {
        args.addAll(['-i', a]);
      }
      if (wantAudio && audios.isEmpty) {
        args.addAll(['-f', 'lavfi', '-i', 'anullsrc=r=48000:cl=stereo']);
      }
      args.addAll(['-map', '0:v']);
      if (audios.length == 2) {
        args.addAll([
          '-filter_complex',
          '[1:a][2:a]amix=inputs=2:duration=longest:normalize=0[a]',
          '-map',
          '[a]',
        ]);
      } else if (wantAudio) {
        args.addAll(['-map', '1:a']);
      }
      args.addAll(['-c:v', 'copy']);
      if (wantAudio) {
        args.addAll([
          '-c:a',
          'aac',
          '-b:a',
          '192k',
          '-ar',
          '48000',
          '-ac',
          '2',
          '-shortest',
        ]);
      }
      args.addAll(['-movflags', '+faststart', part]);
      await FFmpeg.run(args);
      parts.add(part);
    }

    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final name =
        'Kaptura_${now.year}-${two(now.month)}-${two(now.day)}_'
        '${two(now.hour)}-${two(now.minute)}-${two(now.second)}.mp4';
    final out = p.join(_s.outputDir, name);

    if (parts.length == 1) {
      await File(parts.first).rename(out);
    } else {
      final list = File(p.join(dir, 'parts.txt'));
      await list.writeAsString(
        parts.map((f) => "file '${f.replaceAll("'", r"'\''")}'").join('\n'),
      );
      await FFmpeg.run([
        '-f',
        'concat',
        '-safe',
        '0',
        '-i',
        list.path,
        '-c',
        'copy',
        '-movflags',
        '+faststart',
        out,
      ]);
    }
    return out;
  }

  Future<void> _cleanup({required bool deleteSession}) async {
    _ticker?.cancel();
    _ticker = null;
    if (_proc != null) await _stopSegment();
    if (deleteSession) {
      try {
        await _session?.delete(recursive: true);
      } catch (_) {}
    }
    _session = null;
    _segments.clear();
  }

  static String _tail(StringBuffer b) {
    final lines = b.toString().trim().split(RegExp(r'[\r\n]+'));
    return lines.skip(lines.length > 5 ? lines.length - 5 : 0).join('\n');
  }
}
