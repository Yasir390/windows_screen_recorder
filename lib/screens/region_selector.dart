import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../services/ffmpeg.dart';
import '../services/window_modes.dart';

/// Hides the app, screenshots the primary monitor and lets the user drag a
/// rectangle over it. Returns the area in physical screen pixels.
Future<Rect?> pickScreenRegion(BuildContext context) async {
  final shot = p.join(Directory.systemTemp.path, 'kaptura_region.png');
  await windowManager.hide();
  await Future<void>.delayed(const Duration(milliseconds: 350));
  Uint8List bytes;
  ui.Image image;
  try {
    await FFmpeg.screenshot(shot);
    bytes = await File(shot).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    image = (await codec.getNextFrame()).image;
  } catch (e) {
    await windowManager.show();
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Screenshot failed: $e')));
    }
    return null;
  }

  await WindowModes.enterRegionOverlay();
  if (!context.mounted) return null;
  final rect = await Navigator.of(context).push<Rect>(
    PageRouteBuilder(
      opaque: true,
      transitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => _RegionSelectorPage(bytes: bytes, image: image),
    ),
  );
  await WindowModes.exitRegionOverlay();
  return rect;
}

class _RegionSelectorPage extends StatefulWidget {
  const _RegionSelectorPage({required this.bytes, required this.image});
  final Uint8List bytes;
  final ui.Image image;

  @override
  State<_RegionSelectorPage> createState() => _RegionSelectorPageState();
}

class _RegionSelectorPageState extends State<_RegionSelectorPage> {
  Offset? _start;
  Rect? _sel;
  Size _viewSize = Size.zero;

  double get _scaleX => widget.image.width / _viewSize.width;
  double get _scaleY => widget.image.height / _viewSize.height;

  Rect _toPhysical(Rect r) => Rect.fromLTRB(
    (r.left * _scaleX).roundToDouble(),
    (r.top * _scaleY).roundToDouble(),
    (r.right * _scaleX).roundToDouble(),
    (r.bottom * _scaleY).roundToDouble(),
  );

  void _confirm() {
    final s = _sel;
    if (s == null || s.width < 20 || s.height < 20) return;
    Navigator.of(context).pop(_toPhysical(s));
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.enter): _confirm,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: LayoutBuilder(
            builder: (context, c) {
              _viewSize = c.biggest;
              final sel = _sel;
              return GestureDetector(
                onPanStart: (d) => setState(() {
                  _start = d.localPosition;
                  _sel = Rect.fromPoints(d.localPosition, d.localPosition);
                }),
                onPanUpdate: (d) => setState(() {
                  _sel = Rect.fromPoints(_start!, d.localPosition);
                }),
                onDoubleTap: _confirm,
                child: MouseRegion(
                  cursor: SystemMouseCursors.precise,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(
                        widget.bytes,
                        fit: BoxFit.fill,
                        gaplessPlayback: true,
                      ),
                      CustomPaint(painter: _ShadePainter(sel)),
                      if (sel == null)
                        const Center(
                          child: _Hint(
                            'Drag to select the area to record  •  Esc to cancel',
                          ),
                        ),
                      if (sel != null && sel.width > 4) ..._selectionUi(sel),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _selectionUi(Rect sel) {
    final phys = _toPhysical(sel);
    final toolbarTop = sel.bottom + 56 < _viewSize.height
        ? sel.bottom + 8
        : sel.top - 48;
    return [
      Positioned(
        left: sel.left,
        top: sel.top > 30 ? sel.top - 28 : sel.top + 4,
        child: _Hint('${phys.width.toInt()} × ${phys.height.toInt()}'),
      ),
      Positioned(
        left: sel.left.clamp(8, _viewSize.width - 300),
        top: toolbarTop.clamp(8, _viewSize.height - 48),
        child: Material(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.redAccent,
                  ),
                  onPressed: _confirm,
                  icon: const Icon(Icons.fiber_manual_record),
                  label: const Text('Record area'),
                ),
                const SizedBox(width: 6),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ];
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: Colors.black87,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: const TextStyle(color: Colors.white, fontSize: 13),
    ),
  );
}

class _ShadePainter extends CustomPainter {
  _ShadePainter(this.sel);
  final Rect? sel;

  @override
  void paint(Canvas canvas, Size size) {
    final shade = Paint()..color = Colors.black.withValues(alpha: 0.45);
    final full = Path()..addRect(Offset.zero & size);
    if (sel == null) {
      canvas.drawPath(full, shade);
      return;
    }
    final hole = Path()..addRect(sel!);
    canvas.drawPath(Path.combine(PathOperation.difference, full, hole), shade);
    canvas.drawRect(
      sel!,
      Paint()
        ..color = Colors.redAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_ShadePainter old) => old.sel != sel;
}
