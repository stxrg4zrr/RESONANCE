import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../player_controller.dart';
import 'vinyl_style.dart';

/// Custom record editor: Vinyl / Effect / Label.
class VinylEditor extends StatefulWidget {
  const VinylEditor({super.key, required this.look, required this.onChanged, required this.onDone, required this.onPicture, this.onCancel, this.accent = const Color(0xFF3A8FB0)});
  final Color accent; // colour of the song's cover
  final VinylLook look;
  final VoidCallback onChanged, onDone, onPicture;
  final VoidCallback? onCancel;
  @override
  State<VinylEditor> createState() => _VinylEditorState();
}

class _VinylEditorState extends State<VinylEditor> {
  int tab = 1;
  bool dropping = false; // eyedropper active: sheet hidden
  Color? picking; // non-null while the color picker is open
  ValueChanged<Color> apply = (_) {};
  late final int style0 = look.style, fx0 = look.fx, seg0 = look.seg;
  late final Color base0 = look.record, pat0 = look.pattern;
  late final bool cover0 = look.coverAlways, text0 = look.textLabel;
  late final Color ink0 = look.labelText, bg0 = look.labelBg;
  late final String? img0 = look.labelImage;
  VinylLook get look => widget.look;
  bool get light => picking == null && sheetIsLight(look);
  Color get ink => light ? const Color(0xFF2A2A2A) : Colors.white;
  late final bool clear0 = look.clear;
  late final double op0 = look.opacity, blur0 = look.blur, smoke0 = look.smoke;
  late final Color pat20 = look.pattern2;

  @override
  void initState() {
    super.initState();
    // read the starting values before anything changes them
    style0; fx0; seg0; base0; pat0; cover0; text0; ink0; bg0; img0; clear0; op0; blur0; smoke0; pat20;
  }

  void _set(VoidCallback f) {
    setState(() {
      f();
      look.style = 9;
    });
    widget.onChanged();
  }

  void _cancel() {
    look..style = style0..fx = fx0..seg = seg0..record = base0..pattern = pat0..coverAlways = cover0..textLabel = text0..labelText = ink0..labelBg = bg0..labelImage = img0..clear = clear0..opacity = op0..blur = blur0..smoke = smoke0..pattern2 = pat20;
    widget.onCancel?.call();
    widget.onChanged();
    widget.onDone();
  }

  Future<void> _labelPicture() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800);
    if (x == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final copy = await File(x.path).copy('${dir.path}/vinyl_label_${DateTime.now().millisecondsSinceEpoch}');
    if (mounted) _set(() => look.labelImage = copy.path);
  }

  Widget _dot(bool on, VoidCallback tap, {Color? color, Widget? child}) => GestureDetector(
        onTap: tap,
        child: SizedBox.square(
          dimension: 31,
          child: Stack(fit: StackFit.expand, children: [
            child ?? DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
            if (on)
              Center(
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
                ),
              ),
          ]),
        ),
      );

  Widget _row(String name, List<Widget> items, {double width = 164}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(children: [
          Expanded(child: Text(name, style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700))),
          SizedBox(width: width, child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: items)),
        ]),
      );

  /// Three presets and the colour wheel. Without [presets] the first two
  /// follow the song's cover.
  Widget _colors(String name, Color now, ValueChanged<Color> set, [List<Color>? presets]) {
    final list = presets ?? const [songLight, songDeep, Color(0xFF000000)];
    final custom = !list.contains(now);
    return _row(name, [
      for (final c in list) _dot(now == c, () => _set(() => set(c)), color: songColor(c, widget.accent)),
      _dot(custom, () => setState(() {
            apply = set;
            picking = songColor(now, widget.accent);
          }),
          child: DecoratedBox(
              decoration: const BoxDecoration(shape: BoxShape.circle, gradient: SweepGradient(colors: [Colors.red, Colors.yellow, Colors.green, Colors.blue, Colors.purple, Colors.red])),
              child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: songColor(now, widget.accent)))))),
    ]);
  }

  /// Two choices in one pill.
  Widget _pill(List<String> names, int on, ValueChanged<int> tap) => Container(
        height: 36,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(18), border: Border.all(color: ink.withOpacity(.12))),
        child: Row(children: [
          for (final (i, n) in names.indexed)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => tap(i),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: on == i ? ink.withOpacity(.28) : Colors.transparent, borderRadius: BorderRadius.circular(16)),
                  child: Text(n, style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
        ]),
      );

  /// Pill slider with a white knob; [checks] draws the see-through pattern.
  Widget _bar(double value, ValueChanged<double> set, {bool checks = false}) {
    void at(Offset p) => _set(() => set(((p.dx - 15) / 134).clamp(0.0, 1.0)));
    return GestureDetector(
      onTapDown: (d) => at(d.localPosition),
      onHorizontalDragUpdate: (d) => at(d.localPosition),
      child: SizedBox(
        width: 164,
        height: 30,
        child: Stack(children: [
          Positioned.fill(child: ClipRRect(borderRadius: BorderRadius.circular(15), child: CustomPaint(painter: _BarPainter(checks)))),
          Positioned(left: value * 134 + 3, top: 3, width: 24, height: 24, child: const DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white))),
        ]),
      ),
    );
  }

  Widget _circle(IconData icon, VoidCallback tap) => GestureDetector(
        onTap: tap,
        child: CircleAvatar(radius: 15, backgroundColor: ink.withOpacity(.12), child: Icon(icon, size: 18, color: ink)),
      );

  Widget _picker() {
    final h = HSVColor.fromColor(picking!);
    void pick(HSVColor v) => _set(() {
          picking = v.toColor();
          apply(picking!);
        });
    const thumb = BoxDecoration(
        shape: BoxShape.circle,
        border: Border.fromBorderSide(BorderSide(color: Colors.white, width: 2)));
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        _circle(Icons.chevron_left, () => setState(() => picking = null)),
        const Expanded(child: Text('Color', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold))),
        _circle(Icons.colorize, _eyedrop),
      ]),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        final ht = w.clamp(0.0, MediaQuery.sizeOf(context).height * .4);
        void sv(Offset p) => pick(h.withSaturation((p.dx / w).clamp(0.0, 1.0)).withValue(1 - (p.dy / ht).clamp(0.0, 1.0)));
        void hue(Offset p) => pick(h.withHue((p.dx / w).clamp(0.0, 1.0) * 359.9));
        return Column(children: [
          GestureDetector(
            onPanDown: (d) => sv(d.localPosition),
            onPanUpdate: (d) => sv(d.localPosition),
            child: SizedBox(
              width: w,
              height: ht,
              child: Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [
                DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), gradient: LinearGradient(colors: [Colors.white, HSVColor.fromAHSV(1, h.hue, 1, 1).toColor()]))),
                DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black]))),
                Positioned(left: h.saturation * w - 11, top: (1 - h.value) * ht - 11, width: 22, height: 22, child: const DecoratedBox(decoration: thumb)),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          GestureDetector(
            onPanDown: (d) => hue(d.localPosition),
            onPanUpdate: (d) => hue(d.localPosition),
            child: SizedBox(
              width: w,
              height: 22,
              child: Stack(children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      gradient: LinearGradient(colors: [for (var k = 0; k <= 6; k++) HSVColor.fromAHSV(1, (k * 60) % 360, 1, 1).toColor()]),
                    ),
                  ),
                ),
                Positioned(left: h.hue / 360 * (w - 22), width: 22, height: 22, child: const DecoratedBox(decoration: thumb)),
              ]),
            ),
          ),
        ]);
      }),
      const SizedBox(height: 14),
      Row(children: [
        CircleAvatar(radius: 16, backgroundColor: picking),
        const SizedBox(width: 10),
        Expanded(
          child: TextFormField(
            key: ValueKey(picking),
            initialValue: picking!.toARGB32().toRadixString(16).substring(2).toUpperCase(),
            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
                isDense: true,
                prefixText: '# ',
                prefixStyle: const TextStyle(color: Colors.white),
                filled: true,
                fillColor: Colors.white10,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none)),
            onFieldSubmitted: (s) {
              final v = int.tryParse(s, radix: 16);
              if (v != null && s.length == 6) pick(HSVColor.fromColor(Color(0xFF000000 | v)));
            },
          ),
        ),
      ]),
    ]);
  }

  /// Hides the sheet, snapshots the screen and lets a loupe pick a pixel.
  Future<void> _eyedrop() async {
    setState(() => dropping = true);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    RenderRepaintBoundary? root;
    for (RenderObject? o = context.findRenderObject(); o != null; o = o.parent) {
      if (o is RenderRepaintBoundary) root = o;
    }
    if (root == null) {
      setState(() => dropping = false);
      return;
    }
    final image = await root.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = image.width, height = image.height;
    image.dispose();
    if (!mounted) return;
    Color? got;
    if (data != null) {
      got = await showGeneralDialog<Color>(
        context: context,
        barrierColor: Colors.transparent,
        pageBuilder: (_, __, ___) => _Loupe(data, width, height),
      );
    }
    if (!mounted) return;
    setState(() => dropping = false);
    if (got != null) {
      _set(() {
        picking = got;
        apply(got!);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (dropping) return const SizedBox(width: double.infinity, height: 1);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(color: picking != null ? const Color(0xF21C1A1B) : sheetColor(look), borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: SafeArea(
        top: false,
        child: picking != null
            ? _picker()
            : Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  _circle(Icons.close, _cancel),
                  Expanded(
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      for (final (i, n) in const ['Vinyl', 'Effect', 'Label'].indexed)
                        TextButton(onPressed: () => setState(() => tab = i), child: Text(n, style: TextStyle(color: tab == i ? ink : ink.withOpacity(.55), fontSize: 17, fontWeight: FontWeight.bold))),
                    ]),
                  ),
                  IconButton.filled(onPressed: widget.onDone, style: IconButton.styleFrom(backgroundColor: light ? Colors.black : Colors.white, foregroundColor: light ? Colors.white : Colors.black), icon: const Icon(Icons.check)),
                ]),
                const SizedBox(height: 8),
                if (tab == 0) ...[
                  _colors('Color', look.record, (c) => look.record = c, const [Color(0xFF030207), Colors.white, Color(0xFF000000)]),
                  _row('Type', [Expanded(child: _pill(const ['Solid', 'Clear'], look.clear ? 1 : 0, (i) => _set(() => look.clear = i == 1)))]),
                  if (look.clear) ...[
                    _row('Opacity', [_bar(look.opacity, (v) => look.opacity = v, checks: true)]),
                    _row('Blur', [_bar(look.blur, (v) => look.blur = v)]),
                  ],
                ],
                if (tab == 1) ...[
                  _row('Style', width: 204, [
                    for (var i = 0; i < 5; i++)
                      _dot(false, () => _set(() => look.fx = i),
                          child: DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(shape: BoxShape.circle, border: look.fx == i ? Border.all(color: Colors.white, width: 2) : null),
                            child: i == 0
                                ? const CircleAvatar(backgroundColor: Colors.white12, child: RotatedBox(quarterTurns: 1, child: Text('\\', style: TextStyle(color: Colors.white, fontSize: 18))))
                                : customDisc(look, i, widget.accent),
                          )),
                  ]),
                  if (look.fx == 1) ...[
                    _colors('Pattern 1', look.pattern2, (c) => look.pattern2 = c),
                    _colors('Pattern 2', look.pattern, (c) => look.pattern = c),
                  ],
                  if (look.fx == 2) _row('Opacity', [_bar(look.smoke, (v) => look.smoke = v, checks: true)]),
                  if (look.fx > 2) _colors('Pattern', look.pattern, (c) => look.pattern = c),
                ],
                if (tab == 2) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Show Album Cover in Portrait', style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w600)),
                    value: look.coverAlways,
                    activeTrackColor: const Color(0xFF34C759),
                    onChanged: (v) => _set(() => look.coverAlways = v),
                  ),
                  IgnorePointer(
                    ignoring: look.coverAlways,
                    child: Opacity(
                      opacity: look.coverAlways ? .45 : 1,
                      child: Column(children: [
                  _pill(const ['Text', 'Image'], look.textLabel ? 0 : 1, (i) => _set(() => look.textLabel = i == 0)),
                  if (look.textLabel) ...[
                    _colors('Text', look.labelText, (c) => look.labelText = c),
                    _colors('Background', look.labelBg, (c) => look.labelBg = c, const [Color(0xFF030207), Colors.white, Color(0xFF000000)]),
                  ] else
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: GestureDetector(
                        onTap: _labelPicture,
                        child: Builder(builder: (context) {
                          // The picked picture, or else what the record shows now.
                          final cover = context.watch<PlayerController>().current?.album.coverPath;
                          final path = [look.labelImage, cover].whereType<String>().where((p) => File(p).existsSync()).firstOrNull;
                          return CircleAvatar(
                            radius: 44,
                            backgroundColor: ink.withOpacity(.12),
                            backgroundImage: path == null ? null : FileImage(File(path)),
                            child: const Align(alignment: Alignment(0, .55), child: Icon(Icons.camera_alt, color: Colors.white, shadows: [Shadow(color: Colors.black54, blurRadius: 4)])),
                          );
                        }),
                      ),
                    ),
                      ]),
                    ),
                  ),
                ],
              ]),
      ),
    );
  }
}

class _Loupe extends StatefulWidget {
  const _Loupe(this.data, this.width, this.height);
  final ByteData data;
  final int width, height;
  @override
  State<_Loupe> createState() => _LoupeState();
}

class _LoupeState extends State<_Loupe> {
  Offset? at;

  Color _pixel(int x, int y) {
    final i = (y.clamp(0, widget.height - 1) * widget.width + x.clamp(0, widget.width - 1)) * 4;
    final d = widget.data;
    return Color.fromARGB(255, d.getUint8(i), d.getUint8(i + 1), d.getUint8(i + 2));
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final p = at ?? size.center(Offset.zero);
    final x = (p.dx / size.width * widget.width).round();
    final y = (p.dy / size.height * widget.height).round();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanDown: (d) => setState(() => at = d.globalPosition),
      onPanUpdate: (d) => setState(() => at = d.globalPosition),
      onPanEnd: (_) => Navigator.pop(context, _pixel(x, y)),
      onTapUp: (_) => Navigator.pop(context, _pixel(x, y)),
      child: Stack(children: [
        Positioned(
          left: p.dx - 55,
          top: p.dy - 55,
          width: 110,
          height: 110,
          child: CustomPaint(painter: _LoupePainter([
            for (var j = -4; j <= 4; j++)
              for (var i = -4; i <= 4; i++) _pixel(x + i, y + j),
          ])),
        ),
      ]),
    );
  }
}

class _LoupePainter extends CustomPainter {
  _LoupePainter(this.colors);
  final List<Color> colors; // 9 x 9

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final cell = size.width / 9;
    Paint ring(Color col, double w) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..color = col;
    canvas.drawCircle(c, r + 7, ring(const Color(0xE61C1A1B), 12));
    canvas.save();
    canvas.clipPath(Path()..addOval(Offset.zero & size));
    for (var k = 0; k < 81; k++) {
      final rect = Rect.fromLTWH(k % 9 * cell, k ~/ 9 * cell, cell, cell);
      canvas.drawRect(rect, Paint()..color = colors[k]);
      canvas.drawRect(rect, ring(Colors.white38, .7));
    }
    canvas.restore();
    canvas.drawRect(Rect.fromCenter(center: c, width: cell, height: cell), ring(Colors.white, 2));
    canvas.drawCircle(c, r, ring(Colors.white, 3));
  }

  @override
  bool shouldRepaint(_LoupePainter old) => true;
}

class _BarPainter extends CustomPainter {
  const _BarPainter(this.checks);
  final bool checks;
  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawRect(all, Paint()..color = const Color(0xFF222224));
    if (checks) {
      final grey = Paint()..color = const Color(0x88FFFFFF);
      for (var x = 0; x * 6 < size.width; x++) {
        for (var y = 0; y * 6 < size.height; y++) {
          if ((x + y).isEven) canvas.drawRect(Rect.fromLTWH(x * 6, y * 6, 6, 6), grey);
        }
      }
    }
    canvas.drawRect(all, Paint()..shader = const LinearGradient(colors: [Color(0x00FFFFFF), Color(0xFFFFFFFF)]).createShader(all));
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.checks != checks;
}
