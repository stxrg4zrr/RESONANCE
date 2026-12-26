import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../theme.dart';

/// Picks a cover from the gallery. A square (1:1) picture is used as it is;
/// anything else opens the crop screen first. Returns the file path to use,
/// or null if the user cancelled.
Future<String?> pickCoverImage(BuildContext context) async {
  final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600);
  if (x == null) return null;
  final bytes = await File(x.path).readAsBytes();
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final img = frame.image;
  final w = img.width, h = img.height;
  if ((w - h).abs() / math.max(w, h) < 0.01) {
    img.dispose();
    return x.path;
  }
  if (!context.mounted) return null;
  // Opaque full-screen route on the root navigator, no fade, so nothing of
  // the page underneath (or the mini player) can show through.
  final out = await Navigator.of(context, rootNavigator: true).push<String>(
    PageRouteBuilder<String>(
      opaque: true,
      barrierColor: Colors.black,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => CoverCropScreen(image: img),
    ),
  );
  return out;
}

class _CropPainter extends CustomPainter {
  _CropPainter({
    required this.image,
    required this.frame,
    required this.zoom,
    required this.offset,
    required this.quarter,
    required this.mirror,
    this.dim = false,
  });

  final ui.Image image;
  final double frame; // side of the square crop frame, in logical px
  final double zoom;
  final Offset offset;
  final int quarter;
  final bool mirror;
  final bool dim;

  /// Scale that makes the picture exactly cover the frame.
  static double baseScale(ui.Image im, int quarter, double frame) {
    final w = quarter.isOdd ? im.height : im.width;
    final h = quarter.isOdd ? im.width : im.height;
    return frame / math.min(w, h);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    canvas.save();
    canvas.translate(c.dx + offset.dx, c.dy + offset.dy);
    final sc = baseScale(image, quarter, frame) * zoom;
    canvas.scale(sc, sc);
    canvas.rotate(quarter * math.pi / 2);
    if (mirror) canvas.scale(-1, 1);
    canvas.drawImage(
      image,
      Offset(-image.width / 2, -image.height / 2),
      Paint()..filterQuality = FilterQuality.high,
    );
    canvas.restore();

    if (!dim) return;
    final rect = Rect.fromCenter(center: c, width: frame, height: frame);
    // dark veil outside the frame
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRect(rect),
      Paint()..color = const Color(0xFF000000),
    );
    // grid
    final grid = Paint()
      ..color = const Color(0x88FFFFFF)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final dx = rect.left + rect.width * i / 3;
      final dy = rect.top + rect.height * i / 3;
      canvas.drawLine(Offset(dx, rect.top), Offset(dx, rect.bottom), grid);
      canvas.drawLine(Offset(rect.left, dy), Offset(rect.right, dy), grid);
    }
    canvas.drawRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0xCCFFFFFF)
          ..strokeWidth = 1);
    // corner marks (accent colored)
    final cp = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = kChipOrange;
    const l = 22.0;
    for (final corner in [
      [rect.topLeft, 1.0, 1.0],
      [rect.topRight, -1.0, 1.0],
      [rect.bottomLeft, 1.0, -1.0],
      [rect.bottomRight, -1.0, -1.0],
    ]) {
      final o = corner[0] as Offset;
      final sx = corner[1] as double, sy = corner[2] as double;
      canvas.drawLine(o, o + Offset(l * sx, 0), cp);
      canvas.drawLine(o, o + Offset(0, l * sy), cp);
    }
  }

  @override
  bool shouldRepaint(_CropPainter o) =>
      o.zoom != zoom ||
      o.offset != offset ||
      o.quarter != quarter ||
      o.mirror != mirror ||
      o.frame != frame ||
      o.image != image;
}

/// Square crop: drag to move, pinch to zoom, Rotate / Mirror / Crop (re-center)
/// and Cancel / Reset / Done. Cancel and Done use the app color.
class CoverCropScreen extends StatefulWidget {
  const CoverCropScreen({super.key, required this.image});

  final ui.Image image;

  @override
  State<CoverCropScreen> createState() => _CoverCropScreenState();
}

class _CoverCropScreenState extends State<CoverCropScreen> {
  double _zoom = 1;
  Offset _offset = Offset.zero;
  int _quarter = 0;
  bool _mirror = false;
  bool _saving = false;

  double _z0 = 1;
  Offset _o0 = Offset.zero;
  Offset _f0 = Offset.zero;
  double _frame = 300;

  Offset _clamp(Offset o, double zoom) {
    final im = widget.image;
    final w = _quarter.isOdd ? im.height : im.width;
    final h = _quarter.isOdd ? im.width : im.height;
    final sc = _CropPainter.baseScale(im, _quarter, _frame) * zoom;
    final mx = math.max(0.0, w * sc / 2 - _frame / 2);
    final my = math.max(0.0, h * sc / 2 - _frame / 2);
    return Offset(o.dx.clamp(-mx, mx).toDouble(), o.dy.clamp(-my, my).toDouble());
  }

  void _reset() => setState(() {
        _zoom = 1;
        _offset = Offset.zero;
        _quarter = 0;
        _mirror = false;
      });

  void _recenter() => setState(() {
        _zoom = 1;
        _offset = Offset.zero;
      });

  Future<void> _done() async {
    if (_saving) return;
    setState(() => _saving = true);
    const out = 1200.0;
    final k = out / _frame;
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    _CropPainter(
      image: widget.image,
      frame: out,
      zoom: _zoom,
      offset: _offset * k,
      quarter: _quarter,
      mirror: _mirror,
    ).paint(canvas, const Size(out, out));
    final pic = rec.endRecording();
    final img = await pic.toImage(out.toInt(), out.toInt());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/cover_crop_${DateTime.now().millisecondsSinceEpoch}.png');
    await f.writeAsBytes(data!.buffer.asUint8List());
    img.dispose();
    if (mounted) Navigator.of(context).pop(f.path);
  }

  Widget _tool(IconData icon, String label, VoidCallback onTap) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 84,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 28, color: Colors.white),
              const SizedBox(height: 4),
              Text(label,
                  style: const TextStyle(
                      fontFamily: kPoppins, fontSize: 12, color: Colors.white)),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewPadding.bottom;
    return Material(
      color: Colors.black,
      child: SizedBox.expand(
        child: ColoredBox(
          color: Colors.black,
          child: SafeArea(
            bottom: false,
            child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  _frame = math.min(c.maxWidth - 32, c.maxHeight - 32);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: (d) {
                      _z0 = _zoom;
                      _o0 = _offset;
                      _f0 = d.localFocalPoint;
                    },
                    onScaleUpdate: (d) {
                      final z = (_z0 * d.scale).clamp(1.0, 8.0).toDouble();
                      setState(() {
                        _zoom = z;
                        _offset = _clamp(_o0 + (d.localFocalPoint - _f0), z);
                      });
                    },
                    child: ClipRect(
                      child: CustomPaint(
                      size: Size(c.maxWidth, c.maxHeight),
                      painter: _CropPainter(
                        image: widget.image,
                        frame: _frame,
                        zoom: _zoom,
                        offset: _offset,
                        quarter: _quarter,
                        mirror: _mirror,
                        dim: true,
                      ),
                    ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _tool(Icons.rotate_90_degrees_ccw_outlined, 'Rotate', () {
                    setState(() {
                      _quarter = (_quarter + 3) % 4;
                      _offset = Offset.zero;
                    });
                  }),
                  _tool(Icons.flip, 'Mirror', () => setState(() => _mirror = !_mirror)),
                  _tool(Icons.crop_rounded, 'Crop', _recenter),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(8, 4, 8, 6 + bottomInset * 0.4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('Cancel',
                        style: TextStyle(
                            fontFamily: kPoppins,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: kChipOrange)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.restart_alt_rounded, color: Colors.white),
                    onPressed: _reset,
                  ),
                  TextButton(
                    onPressed: _saving ? null : _done,
                    child: Text('Done',
                        style: TextStyle(
                            fontFamily: kPoppins,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: kChipOrange)),
                  ),
                ],
              ),
            ),
          ],
            ),
          ),
        ),
      ),
    );
  }
}
