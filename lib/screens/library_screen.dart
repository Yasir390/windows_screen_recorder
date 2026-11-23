import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../services/ffmpeg.dart';
import '../services/native.dart';
import '../services/settings.dart';
import '../widgets/recording_bar.dart' show formatDuration;
import 'trimmer_screen.dart';

class _Video {
  _Video(this.file, this.stat);
  final File file;
  final FileStat stat;
  String get name => p.basename(file.path);
}

/// Grid of saved recordings in the output folder.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.refresh});
  final Listenable refresh;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<_Video>? _videos;

  String get _dir => AppSettings.instance.outputDir;

  @override
  void initState() {
    super.initState();
    widget.refresh.addListener(_load);
    AppSettings.instance.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.refresh.removeListener(_load);
    AppSettings.instance.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final dir = Directory(_dir);
    final list = <_Video>[];
    if (await dir.exists()) {
      await for (final e in dir.list()) {
        if (e is File && e.path.toLowerCase().endsWith('.mp4')) {
          list.add(_Video(e, await e.stat()));
        }
      }
    }
    list.sort((a, b) => b.stat.modified.compareTo(a.stat.modified));
    if (mounted) setState(() => _videos = list);
  }

  Future<void> _delete(_Video v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete recording?'),
        content: Text('"${v.name}" will be moved to the Recycle Bin.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await Native.moveToRecycleBin(v.file.path);
    _load();
  }

  Future<void> _openTrimmer(_Video v) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => TrimmerScreen(path: v.file.path)),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final videos = _videos;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 28, 24, 12),
          child: Row(
            children: [
              Expanded(
                child: Text('Recordings', style: theme.textTheme.headlineSmall),
              ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: _load,
                icon: const Icon(Icons.refresh),
              ),
              const SizedBox(width: 4),
              OutlinedButton.icon(
                onPressed: () => Process.run('explorer', [_dir]),
                icon: const Icon(Icons.folder_open),
                label: const Text('Open folder'),
              ),
            ],
          ),
        ),
        Expanded(
          child: videos == null
              ? const Center(child: CircularProgressIndicator())
              : videos.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.video_library_outlined,
                        size: 56,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      const Text('No recordings yet'),
                    ],
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(32, 4, 32, 32),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 300,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                    childAspectRatio: 1.05,
                  ),
                  itemCount: videos.length,
                  itemBuilder: (context, i) => _VideoCard(
                    key: ValueKey(videos[i].file.path),
                    video: videos[i],
                    onOpen: () => _openTrimmer(videos[i]),
                    onDelete: () => _delete(videos[i]),
                  ),
                ),
        ),
      ],
    );
  }
}

class _VideoCard extends StatefulWidget {
  const _VideoCard({
    super.key,
    required this.video,
    required this.onOpen,
    required this.onDelete,
  });
  final _Video video;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  State<_VideoCard> createState() => _VideoCardState();
}

class _VideoCardState extends State<_VideoCard> {
  String? _thumb;
  Duration? _duration;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    final v = widget.video;
    final cache = Directory(
      p.join(AppSettings.instance.outputDir, '.kaptura_tmp', 'thumbs'),
    );
    await cache.create(recursive: true);
    final thumb = p.join(
      cache.path,
      '${p.basenameWithoutExtension(v.name)}_${v.stat.modified.millisecondsSinceEpoch}.jpg',
    );
    if (!File(thumb).existsSync()) await FFmpeg.thumbnail(v.file.path, thumb);
    final d = await FFmpeg.duration(v.file.path);
    if (!mounted) return;
    setState(() {
      _thumb = File(thumb).existsSync() ? thumb : null;
      _duration = d;
    });
  }

  String _size(int bytes) {
    if (bytes > 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
    if (bytes > 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final v = widget.video;
    final m = v.stat.modified;
    String two(int x) => x.toString().padLeft(2, '0');
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    color: Colors.black,
                    child: _thumb == null
                        ? const Icon(
                            Icons.movie_outlined,
                            color: Colors.white38,
                            size: 40,
                          )
                        : Image.file(File(_thumb!), fit: BoxFit.contain),
                  ),
                  if (_duration != null)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          formatDuration(_duration!),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          v.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                        Text(
                          '${m.year}-${two(m.month)}-${two(m.day)} ${two(m.hour)}:${two(m.minute)}'
                          '  •  ${_size(v.stat.size)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (a) {
                      switch (a) {
                        case 'trim':
                          widget.onOpen();
                        case 'show':
                          Process.run('explorer', ['/select,', v.file.path]);
                        case 'delete':
                          widget.onDelete();
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'trim', child: Text('Play / Trim')),
                      PopupMenuItem(
                        value: 'show',
                        child: Text('Show in folder'),
                      ),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
