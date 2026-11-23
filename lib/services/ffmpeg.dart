import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// A hardware or software H.264 encoder that FFmpeg can use on this PC.
class VideoEncoder {
  const VideoEncoder(this.name, this.label, this.pixFmt, this.extraArgs);

  final String name;
  final String label;
  final String pixFmt;
  final List<String> extraArgs;

  bool get isHardware => name != software.name;

  static const software = VideoEncoder(
    'libopenh264',
    'Software (OpenH264)',
    'yuv420p',
    [],
  );

  static const hardwareCandidates = [
    VideoEncoder('h264_nvenc', 'NVIDIA NVENC (GPU)', 'nv12', [
      '-preset',
      'p4',
      '-rc',
      'vbr',
    ]),
    VideoEncoder('h264_qsv', 'Intel Quick Sync (GPU)', 'nv12', [
      '-preset',
      'faster',
    ]),
    VideoEncoder('h264_amf', 'AMD AMF (GPU)', 'nv12', ['-quality', 'speed']),
    VideoEncoder('h264_mf', 'Windows Media Foundation', 'nv12', [
      '-hw_encoding',
      '1',
    ]),
  ];
}

/// Thin wrapper around the bundled ffmpeg.exe.
class FFmpeg {
  FFmpeg._();

  static String? _path;
  static Future<VideoEncoder>? _encoder;

  /// ffmpeg.exe shipped next to kaptura.exe (see windows/CMakeLists.txt),
  /// falling back to one on PATH.
  static String get path {
    if (_path != null) return _path!;
    final bundled = p.join(
      p.dirname(Platform.resolvedExecutable),
      'ffmpeg',
      'ffmpeg.exe',
    );
    _path = File(bundled).existsSync() ? bundled : 'ffmpeg';
    return _path!;
  }

  static Future<bool> isAvailable() async {
    try {
      final r = await Process.run(path, ['-hide_banner', '-version']);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// Picks the fastest working encoder (GPU first). Cached after first call.
  static Future<VideoEncoder> bestEncoder() => _encoder ??= _detectEncoder();

  static Future<VideoEncoder> _detectEncoder() async {
    for (final enc in VideoEncoder.hardwareCandidates) {
      try {
        final proc = await Process.start(path, [
          '-hide_banner',
          '-loglevel',
          'error',
          '-f',
          'lavfi',
          '-i',
          'color=c=black:s=1280x720:r=30:d=0.3',
          '-pix_fmt',
          enc.pixFmt,
          '-c:v',
          enc.name,
          ...enc.extraArgs,
          '-f',
          'null',
          '-',
        ]);
        unawaited(proc.stdout.drain<void>());
        unawaited(proc.stderr.drain<void>());
        final code = await proc.exitCode.timeout(
          const Duration(seconds: 10),
          onTimeout: () {
            proc.kill();
            return -1;
          },
        );
        if (code == 0) return enc;
      } catch (_) {}
    }
    return VideoEncoder.software;
  }

  /// Runs ffmpeg to completion. Throws [FFmpegException] on failure.
  /// [onTime] receives progress (the `time=` value) while encoding.
  static Future<void> run(
    List<String> args, {
    void Function(Duration)? onTime,
  }) async {
    final proc = await Process.start(path, ['-hide_banner', '-y', ...args]);
    unawaited(proc.stdout.drain<void>());
    final log = StringBuffer();
    final timeRe = RegExp(r'time=(\d+):(\d+):(\d+)\.(\d+)');
    await proc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach((chunk) {
          log.write(chunk);
          if (log.length > 20000) {
            final s = log.toString();
            log
              ..clear()
              ..write(s.substring(s.length - 10000));
          }
          if (onTime != null) {
            final m = timeRe.allMatches(chunk).lastOrNull;
            if (m != null) onTime(parseHms(m));
          }
        });
    final code = await proc.exitCode;
    if (code != 0) throw FFmpegException(code, log.toString());
  }

  static Duration parseHms(RegExpMatch m) {
    final frac = m.group(4)!;
    return Duration(
      hours: int.parse(m.group(1)!),
      minutes: int.parse(m.group(2)!),
      seconds: int.parse(m.group(3)!),
      milliseconds: (double.parse('0.$frac') * 1000).round(),
    );
  }

  /// Video duration, read from ffmpeg's input summary.
  static Future<Duration?> duration(String file) async {
    try {
      final r = await Process.run(path, [
        '-hide_banner',
        '-i',
        file,
      ], stderrEncoding: const Utf8Codec(allowMalformed: true));
      final m = RegExp(r'Duration: (\d+):(\d+):(\d+)\.(\d+)')
          .firstMatch(r.stderr as String);
      return m == null ? null : parseHms(m);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> thumbnail(String video, String out) async {
    try {
      await run([
        '-ss',
        '0.5',
        '-i',
        video,
        '-frames:v',
        '1',
        '-vf',
        'scale=480:-2',
        '-q:v',
        '4',
        out,
      ]);
      return File(out).existsSync();
    } catch (_) {
      return false;
    }
  }

  /// Screenshot of the primary monitor in physical pixels.
  static Future<void> screenshot(String out) async {
    try {
      await run([
        '-f',
        'lavfi',
        '-i',
        'ddagrab=output_idx=0:framerate=10,hwdownload,format=bgra',
        '-frames:v',
        '3',
        '-update',
        '1',
        out,
      ]);
    } catch (_) {
      await run(['-f', 'gdigrab', '-i', 'desktop', '-frames:v', '1', out]);
    }
  }
}

class FFmpegException implements Exception {
  FFmpegException(this.exitCode, this.log);
  final int exitCode;
  final String log;

  String get lastLines {
    final lines = log.trim().split(RegExp(r'[\r\n]+'));
    return lines.skip(lines.length > 6 ? lines.length - 6 : 0).join('\n');
  }

  @override
  String toString() => 'FFmpeg failed ($exitCode):\n$lastLines';
}
