import '../art_color.dart';
import '../player_controller.dart';
import 'package:provider/provider.dart';
import 'dart:ui' as ui;
import 'dart:ui' show ImageFilter;
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle, HapticFeedback;
import 'package:hive/hive.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'vinyl_editor.dart';

/// Look of the record player: record style drawer, LED glow and Player Theme.

enum VinylPanel { none, style, theme }

/// Tonearm / hardware button colors: white, dark grey, black.
const armColors = [Color(0xFFEFEDE8), Color(0xFF232323), Color(0xFF111111)];

/// Stand-ins for "a colour from the song's cover"; resolved when drawn.
const songLight = Color(0x01000001), songDeep = Color(0x01000002);
Color songColor(Color c, Color song) {
  if (c != songLight && c != songDeep) return c;
  final h = HSLColor.fromColor(song);
  final grey = h.saturation < .08;
  return h.withSaturation(grey ? h.saturation : (c == songLight ? .6 : .85)).withLightness(c == songLight ? .62 : .41).toColor();
}

class VinylLook {
  int style = 0; // 0 shuffle, 1-6 built in, 7 own color, 8 own picture
  int bg = 0; // 0 cover colors, 1 charcoal, 2 black, 3 cream, 4 own color
  int led = 0; // 0 off, 1 red, 2 blue, 3 purple
  int arm = 2; // index into armColors
  Color customBg = const Color(0xFFBA2B31);
  Color record = const Color(0xFF030207);
  String? image;
  int fx = 0, seg = 1; // editor design (style 9)
  Color pattern = songLight, pattern2 = const Color(0xFF000000); // pattern2: splatter drops
  double smoke = .3;
  bool coverAlways = false, textLabel = false;
  Color labelText = songLight, labelBg = const Color(0xFF030207);
  String? labelImage;
  bool clear = true;
  double opacity = .65, blur = .35;

  Color? beigeInk; // second color of the playing cover, if that cover is beige
  bool get beigeCover => beigeInk != null;

  /// Beige theme (cream, or an own beige color) or a mostly beige cover.
  bool get beigeTheme => bg == 3 || (plainBg != null && isBeige(plainBg!));
  bool get beige => beigeTheme || beigeCover;

  /// Saved custom records (JSON); [design] is the one held in the fields above.
  List<String> designs = [];
  int design = 0;

  String snapshot() => jsonEncode({
        'fx': fx, 'seg': seg, 'pattern': pattern.toARGB32(), 'pattern2': pattern2.toARGB32(),
        'record': record.toARGB32(), 'smoke': smoke, 'clear': clear, 'opacity': opacity, 'blur': blur,
        'cover': coverAlways, 'text': textLabel, 'ink': labelText.toARGB32(), 'paper': labelBg.toARGB32(),
        'image': labelImage,
      });

  /// Loads a saved record into the fields; '{}' gives a fresh one.
  void apply(String json) {
    final m = jsonDecode(json) as Map<String, dynamic>;
    fx = m['fx'] ?? 0;
    seg = m['seg'] ?? 1;
    pattern = Color(m['pattern'] ?? 0x01000001);
    pattern2 = Color(m['pattern2'] ?? 0xFF000000);
    record = Color(m['record'] ?? 0xFF030207);
    smoke = (m['smoke'] as num? ?? .3).toDouble();
    clear = m['clear'] ?? true;
    opacity = (m['opacity'] as num? ?? .65).toDouble();
    blur = (m['blur'] as num? ?? .35).toDouble();
    coverAlways = m['cover'] ?? false;
    textLabel = m['text'] ?? false;
    labelText = Color(m['ink'] ?? 0x01000001);
    labelBg = Color(m['paper'] ?? 0xFF030207);
    labelImage = m['image'];
  }

  static const _leds = [null, Color(0xFFFF2D2D), Color(0xFF2D7BFF), Color(0xFFA63DFF)];
  Color? get ledColor => _leds[led.clamp(0, 3)];
  Color? get plainBg => [
        null,
        const Color(0xFF333333),
        const Color(0xFF0A0A0A),
        const Color(0xFFF0EDE6),
        customBg,
      ][bg.clamp(0, 4)];

  void load(Box<String>? box) {
    int n(String k, int d) => int.tryParse(box?.get(k) ?? '') ?? d;
    style = n('vinylStyle', 0);
    bg = n('vinylBg', 0);
    led = n('vinylLed', 0);
    arm = n('vinylArm', 2);
    customBg = Color(n('vinylCustomBg', 0xFFBA2B31));
    record = Color(n('vinylWax', 0xFF030207));
    image = box?.get('vinylImage');
    fx = n('vinylFx', 0);
    seg = n('vinylSeg', 1);
    pattern = Color(n('vinylPattern', 0x01000001));
    coverAlways = n('vinylCover', 0) == 1;
    textLabel = n('vinylTextLabel', 0) == 1;
    labelText = Color(n('vinylLabelText', 0x01000001));
    labelBg = Color(n('vinylLabelBg', 0xFF030207));
    labelImage = box?.get('vinylLabelImage');
    pattern2 = Color(n('vinylPattern2', 0xFF000000));
    smoke = n('vinylSmoke', 30) / 100;
    clear = n('vinylClear', 1) == 1;
    opacity = n('vinylOpacity', 65) / 100;
    blur = n('vinylBlur', 35) / 100;
    // Before there was a list, the one custom record lived in the fields.
    final saved = box?.get('vinylDesigns');
    designs = saved == null ? [snapshot()] : List<String>.from(jsonDecode(saved));
    design = n('vinylDesign', 0);
    if (style == 8 && (image == null || !File(image!).existsSync())) style = 0;
  }

  void save(Box<String>? box) {
    if (design >= 0 && design < designs.length) designs[design] = snapshot();
    box?.put('vinylDesigns', jsonEncode(designs));
    box?.put('vinylDesign', '$design');
    box?.put('vinylStyle', '$style');
    box?.put('vinylFx', '$fx');
    box?.put('vinylSeg', '$seg');
    box?.put('vinylPattern', '${pattern.toARGB32()}');
    box?.put('vinylCover', coverAlways ? '1' : '0');
    box?.put('vinylTextLabel', textLabel ? '1' : '0');
    box?.put('vinylLabelText', '${labelText.toARGB32()}');
    box?.put('vinylLabelBg', '${labelBg.toARGB32()}');
    box?.put('vinylLabelImage', labelImage ?? '');
    box?.put('vinylBg', '$bg');
    box?.put('vinylPattern2', '${pattern2.toARGB32()}');
    box?.put('vinylSmoke', '${(smoke * 100).round()}');
    box?.put('vinylClear', clear ? '1' : '0');
    box?.put('vinylOpacity', '${(opacity * 100).round()}');
    box?.put('vinylBlur', '${(blur * 100).round()}');
    box?.put('vinylLed', '$led');
    box?.put('vinylArm', '$arm');
    box?.put('vinylCustomBg', '${customBg.toARGB32()}');
    box?.put('vinylWax', '${record.toARGB32()}');
    if (image != null) box?.put('vinylImage', image!);
  }
}

/// A deep, muted shade of the song's colour, for see-through wax.
Color _smokeTint(Color song) {
  final hsl = HSLColor.fromColor(song);
  return hsl.withSaturation((hsl.saturation * .4).clamp(0.0, .22)).withLightness(.3).toColor();
}

/// The song's colour, bright enough to read on dark wax.
Color _songTint(Color song) {
  final hsl = HSLColor.fromColor(song);
  return hsl.withSaturation((hsl.saturation * 1.1).clamp(0.0, .75)).withLightness(.63).toColor();
}

bool isBeige(Color c) {
  final h = HSLColor.fromColor(c);
  return h.hue >= 20 && h.hue <= 55 && h.saturation >= .08 && h.saturation <= .65 && h.lightness >= .25 && h.lightness <= .92;
}

final _beigeCovers = <String, Color?>{};

/// For a mostly beige cover (at least half of its lit pixels), its second color:
/// the most common one that isn't beige. Null for any other cover.
Future<Color?> beigeSecondOf(String? path) async {
  if (path == null || !File(path).existsSync()) return null;
  if (_beigeCovers.containsKey(path)) return _beigeCovers[path];
  try {
    final codec = await ui.instantiateImageCodec(await File(path).readAsBytes(), targetWidth: 32);
    final image = (await codec.getNextFrame()).image;
    final d = (await image.toByteData())!;
    image.dispose();
    var lit = 0, beige = 0;
    final others = <int, List<int>>{}; // coarse color -> [count, r, g, b]
    for (var i = 0; i < d.lengthInBytes; i += 4) {
      final r = d.getUint8(i), g = d.getUint8(i + 1), b = d.getUint8(i + 2);
      final c = Color.fromARGB(255, r, g, b);
      final dark = HSLColor.fromColor(c).lightness < .2;
      if (!dark) lit++;
      if (!dark && isBeige(c)) {
        beige++;
        continue;
      }
      final sum = others.putIfAbsent((r >> 6) << 4 | (g >> 6) << 2 | b >> 6, () => [0, 0, 0, 0]);
      sum[0]++;
      sum[1] += r;
      sum[2] += g;
      sum[3] += b;
    }
    Color? second;
    if (lit > 0 && beige * 2 >= lit) {
      final top = others.values.fold<List<int>?>(null, (best, s) => best == null || s[0] > best[0] ? s : best);
      second = top == null ? const Color(0xFF1A1512) : Color.fromARGB(255, top[1] ~/ top[0], top[2] ~/ top[0], top[3] ~/ top[0]);
    }
    return _beigeCovers[path] = second;
  } catch (e) {
    debugPrint('beige cover: $e');
    return null;
  }
}

/// Splatter drops on beige wax. A beige cover gives its second color; any other
/// cover gives its main one. Kept dark enough to show on the wax.
Color _dropColor(VinylLook look, Color song) {
  final h = HSLColor.fromColor(look.beigeInk ?? song);
  return h.withLightness(h.lightness.clamp(.06, .45)).toColor();
}

/// Light on the plain black record: left and right. It never turns with the disc.
const vinylShine = AssetImage('assets/vinyls/shine_1.png');
const _shine2 = AssetImage('assets/vinyls/shine_2.png');

/// The fixed highlights of a built-in record, or null if it has none.
/// The beige pressings already carry their own highlights.
AssetImage? shineFor(int style, VinylLook look) => look.beige ? null : (style == 1 ? vinylShine : (style == 2 ? _shine2 : null));

/// One record (without its center label). Used by every place that shows one.
Widget vinylDisc(VinylLook look, bool loaded, int style, Color accent) {
  // No song: the bare platter with its felt mat.
  if (!loaded) return Image.asset('assets/vinyls/platter.png', fit: BoxFit.fill, filterQuality: FilterQuality.medium);
  if (style == 9) return customDisc(look, look.fx, accent);
  final paint = CustomPaint(
    painter: CachedDiscPainter(DiscPainter(loaded, style, accent, custom: look.record)),
    size: Size.infinite,
  );
  if (look.beige && style >= 1 && style <= 6) {
    const tan = Color(0xFFA8977B);
    return Stack(fit: StackFit.expand, children: [
      Image.asset('assets/vinyls/beige_$style.png', filterQuality: FilterQuality.medium, gaplessPlayback: true),
      if (style == 3)
        Image.asset('assets/vinyls/beige_tint_3.png',
            color: _dropColor(look, accent), colorBlendMode: BlendMode.srcIn, filterQuality: FilterQuality.medium, gaplessPlayback: true),
      // Tan label; the album cover is drawn over it on the deck.
      const Center(
        child: FractionallySizedBox(
          widthFactor: .455,
          heightFactor: .455,
          child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: tan)),
        ),
      ),
      const Center(child: FractionallySizedBox(widthFactor: .07, heightFactor: .07, child: CircleAvatar(backgroundColor: Color(0xFF4A4238)))),
    ]);
  }
  // Built-in records are the original artwork, taken from captures of the app.
  if (loaded && style >= 1 && style <= 6) {
    return Stack(fit: StackFit.expand, children: [
      // Dark centre with a spindle ring; the album cover is drawn over it on the deck.
      Center(
        child: FractionallySizedBox(
          widthFactor: .455,
          heightFactor: .455,
          child: DecoratedBox(
            decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF05040A)),
            child: Center(
              child: FractionallySizedBox(
                widthFactor: style == 1 ? .26 : .16,
                heightFactor: style == 1 ? .26 : .16,
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        shape: BoxShape.circle, border: Border.all(color: style == 1 ? Colors.white12 : Colors.white24))),
              ),
            ),
          ),
        ),
      ),
      // The second record is clear wax smoked in the song's colour.
      Image.asset('assets/vinyls/pressing_$style.png',
          color: style == 2 ? _smokeTint(accent) : null,
          colorBlendMode: style == 2 ? BlendMode.modulate : null,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true),
      // Splatter, pour and burst take the song's colour. Grey covers stay grey.
      if (style == 3 || style == 5 || style == 6)
        Image.asset('assets/vinyls/tint_$style.png',
            color: _songTint(accent),
            colorBlendMode: BlendMode.modulate,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true),
    ]);
  }
  final image = look.image;
  if (!loaded || style != 8 || image == null) return paint;
  return Stack(fit: StackFit.expand, children: [
    ClipOval(child: Image.file(File(image), fit: BoxFit.cover, cacheWidth: 900, gaplessPlayback: true)),
    paint,
  ]);
}

const _defaultWax = Color(0xFF030207);

/// The editor's record, built from the same artwork as the app's records.
/// [fx]: 0 plain, 1 splatter, 2 smoke, 3 pour, 4 burst.
Widget customDisc(VinylLook look, int fx, Color accent) {
  Widget art(String name, [Color? tint]) => Image.asset('assets/vinyls/$name.png',
      color: tint, colorBlendMode: tint == null ? null : BlendMode.modulate, filterQuality: FilterQuality.medium, gaplessPlayback: true);
  final pressing = const [2, 3, 4, 5, 6][fx];
  Widget wax = art('pressing_$pressing');
  // Untouched by default; another record color shifts the wax towards it.
  final c = look.record;
  if (c != _defaultWax) {
    List<double> row(int v) => [.18, .61, .06, 0, (v - 55) * .85];
    wax = ColorFiltered(
      colorFilter: ColorFilter.matrix([
        ...row((c.toARGB32() >> 16) & 255),
        ...row((c.toARGB32() >> 8) & 255),
        ...row(c.toARGB32() & 255),
        0, 0, 0, 1, 0,
      ]),
      child: wax,
    );
  }
  final tint = songColor(look.pattern, accent);
  Widget disc = Stack(fit: StackFit.expand, children: [
    if (fx == 2) ...[art('pressing_2'), Opacity(opacity: .3 + .7 * look.smoke, child: wax)] else wax,
    // Splatter's second color: the same drops, turned.
    if (fx == 1) Transform.rotate(angle: .65, child: art('tint_3', songColor(look.pattern2, accent))),
    if (fx == 1 || fx == 3 || fx == 4) art('tint_$pressing', tint),
  ]);
  if (look.clear) disc = Opacity(opacity: .55 + look.opacity * .45, child: disc);
  disc = Stack(fit: StackFit.expand, children: [
    if (look.clear)
      ClipOval(child: BackdropFilter(filter: ImageFilter.blur(sigmaX: look.blur * 16, sigmaY: look.blur * 16), child: const SizedBox.expand())),
    disc,
    const Center(
      child: FractionallySizedBox(
        widthFactor: .455,
        heightFactor: .455,
        child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: Color(0xFF05040A))),
      ),
    ),
  ]);
  return disc;
}

/// Draws a [DiscPainter] once into a bitmap and reuses it. A record has hundreds
/// of blurred strokes, too slow to redraw on every frame of the spin.
class CachedDiscPainter extends CustomPainter {
  CachedDiscPainter(this.disc);
  final DiscPainter disc;

  static final _cache = <Object, ui.Image>{}; // oldest first
  static int _bytes = 0;
  static const _maxBytes = 48 * 1024 * 1024;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final dpr = ui.PlatformDispatcher.instance.views.first.devicePixelRatio;
    final px = (size.width * dpr).ceil().clamp(1, 1600).toInt();
    final key = (px, disc.loaded, disc.style, disc.accent, disc.custom, disc.pattern, disc.pattern2, disc.segments);
    var image = _cache.remove(key);
    if (image == null) {
      final recorder = ui.PictureRecorder();
      final c = Canvas(recorder)..scale(px / size.width);
      disc.paint(c, Size.square(size.width));
      final picture = recorder.endRecording();
      image = picture.toImageSync(px, px);
      picture.dispose();
      _bytes += px * px * 4;
    }
    _cache[key] = image;
    while (_bytes > _maxBytes && _cache.length > 1) {
      final old = _cache.remove(_cache.keys.first)!;
      _bytes -= old.width * old.height * 4;
      old.dispose();
    }
    canvas.drawImageRect(image, Rect.fromLTWH(0, 0, px.toDouble(), px.toDouble()), Offset.zero & Size.square(size.width),
        Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(CachedDiscPainter old) => disc.shouldRepaint(old.disc);
}

/// Shades offered by the Player Theme strip and the own-record-color picker.
final List<Color> _shades = [
  for (var h = 0; h < 360; h += 30)
    for (final l in const [.30, .45, .65, .82]) HSLColor.fromAHSL(1, h.toDouble(), .6, l).toColor(),
  for (final l in const [.15, .35, .6, .85]) HSLColor.fromAHSL(1, 0, 0, l).toColor(),
];

/// The settings sheets follow the player theme: cream on light themes,
/// charcoal tinted with the theme colour on darker ones.
bool sheetIsLight(VinylLook look) => (look.plainBg?.computeLuminance() ?? 0) > .28;
Color sheetColor(VinylLook look) {
  final bg = look.plainBg;
  if (sheetIsLight(look)) return Color.lerp(const Color(0xFFF1EDE5), bg, .06)!;
  return bg == null ? const Color(0xFF1C1C1E) : Color.lerp(const Color(0xFF1C1C1E), bg, .16)!;
}

/// A panel rises a little, grows and comes into focus. Closing runs it backwards.
Widget vinylPanelMotion(Widget child, Animation<double> anim, double s) => AnimatedBuilder(
      animation: anim,
      child: child,
      builder: (_, child) {
        final v = anim.value.clamp(0.0, 1.0);
        final blur = (1 - v) * 8 * s;
        return IgnorePointer(
          ignoring: anim.status == AnimationStatus.reverse,
          child: Opacity(
            opacity: v,
            child: Transform.translate(
              offset: Offset(0, (1 - v) * 16 * s),
              child: Transform.scale(
                scale: .95 + .05 * v,
                child: ImageFiltered(
                  enabled: blur > .05,
                  imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.decal),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );

class VinylStylePanel extends StatefulWidget {
  const VinylStylePanel({
    super.key,
    required this.look,
    required this.accent,
    required this.onChanged,
    required this.onTheme,
    required this.onClose,
  });
  final VinylLook look;
  final Color accent;
  final VoidCallback onChanged, onTheme, onClose;
  @override
  State<VinylStylePanel> createState() => _VinylStylePanelState();
}

class _VinylStylePanelState extends State<VinylStylePanel> {
  bool _custom = false; // "+" opened
  int _edits = 0; // gives every opening of the editor its own state

  VinylLook get look => widget.look;

  Future<void> _pickImage() async {
    try {
      final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1200);
      if (x == null) return;
      final dir = await getApplicationDocumentsDirectory();
      final copy = await File(x.path).copy('${dir.path}/vinyl_record_${DateTime.now().millisecondsSinceEpoch}');
      final old = look.image;
      look.image = copy.path;
      look.style = 8;
      if (mounted) widget.onChanged();
      if (old != null && File(old).existsSync()) await File(old).delete();
    } catch (e) {
      debugPrint('vinyl image: $e');
    }
  }

  void _set(VoidCallback f) {
    f();
    widget.onChanged();
  }

  int? _newFrom, _styleFrom; // set while "+" is making a new record

  void _select(int i) => _set(() {
        look.design = i;
        look.apply(look.designs[i]);
        look.style = 9;
      });

  void _add() {
    _newFrom = look.design;
    _styleFrom = look.style;
    look.designs.add('{}');
    _select(look.designs.length - 1);
    setState(() => _custom = true);
  }

  /// Cancel after "+": drop the new record and go back.
  void _discard() {
    final from = _newFrom;
    if (from == null) return;
    look.designs.removeLast();
    look.design = from;
    if (from >= 0 && from < look.designs.length) look.apply(look.designs[from]);
    look.style = _styleFrom!;
  }

  Future<void> _menu(int i, Offset at) async {
    HapticFeedback.lightImpact();
    final screen = MediaQuery.sizeOf(context);
    final picked = await showGeneralDialog<int>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 140),
      transitionBuilder: (_, a, __, child) => FadeTransition(opacity: CurvedAnimation(parent: a, curve: Curves.easeOut), child: child),
      pageBuilder: (dialog, _, __) {
        Widget item(int id, IconData icon, String name, [Color color = Colors.white]) => InkWell(
              onTap: () => Navigator.pop(dialog, id),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                child: Row(children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 20),
                  Text(name, style: TextStyle(color: color, fontSize: 17, fontWeight: FontWeight.w500)),
                ]),
              ),
            );
        return Stack(children: [
          Positioned(
            left: at.dx.clamp(8.0, screen.width - 208),
            top: (at.dy + 30).clamp(8.0, screen.height - 180),
            width: 200,
            child: Material(
              color: const Color(0xF2252525),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: Colors.white24)),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                item(0, Icons.tune, 'Edit'),
                item(1, Icons.motion_photos_on_outlined, 'Duplicate'),
                item(2, Icons.delete_outline, 'Delete', const Color(0xFFF2B8B5)),
              ]),
            ),
          ),
        ]);
      },
    );
    if (!mounted || picked == null) return;
    if (picked == 0) {
      _newFrom = null;
      _select(i);
      setState(() => _custom = true);
    } else if (picked == 1) {
      look.designs.insert(i + 1, look.designs[i]);
      if (look.design > i) look.design++;
      _select(i + 1);
    } else {
      _set(() {
        final current = look.design == i;
        look.designs.removeAt(i);
        if (look.design > i) look.design--;
        if (!current) return;
        if (look.designs.isEmpty) {
          look.design = -1;
          if (look.style == 9) look.style = 0;
        } else {
          look.design = i.clamp(0, look.designs.length - 1);
          look.apply(look.designs[look.design]);
        }
      });
    }
  }

  Widget _thumb(int i) {
    final d = i == look.design ? look : (VinylLook()..apply(look.designs[i]));
    return customDisc(d, d.fx, widget.accent);
  }

  Widget _round(Widget child, bool on, VoidCallback tap) => GestureDetector(
        onTap: tap,
        child: Container(
          width: 40,
          height: 40,
          
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
              shape: BoxShape.circle, border: Border.all(
                  color: on ? (sheetIsLight(look) ? const Color(0xFF2E2C2A) : Colors.white) : Colors.transparent, width: 2)),
          child: child,
        ),
      );

  Widget _swatch(Color color, bool on, VoidCallback tap, {Widget? child}) => GestureDetector(
        onTap: tap,
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: color,
              gradient: color == widget.accent
                  ? RadialGradient(center: const Alignment(0, -.4), radius: .9, colors: [color, const Color(0xFF12070A)])
                  : null,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: on ? Colors.white : Colors.white12, width: on ? 2 : 1)),
          child: child,
        ),
      );

  /// The custom editor opens and closes with the same motion as the panel.
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeOutCubic,
        layoutBuilder: (cur, old) => Stack(
            alignment: Alignment.bottomCenter,
            fit: StackFit.passthrough,
            children: [...old, if (cur != null) cur]),
        transitionBuilder: (child, anim) => vinylPanelMotion(child, anim, 1),
        child: KeyedSubtree(
          key: ValueKey(_custom ? 'editor $_edits' : 'list'),
          child: _content(context),
        ),
      );

  Widget _content(BuildContext context) {
    if (_custom) {
      return VinylEditor(accent: widget.accent, look: look, onChanged: widget.onChanged, onPicture: _pickImage, onCancel: _discard, onDone: () => setState(() {
        _custom = false;
        _edits++;
      }));
    }
    // No backdrop: the controls sit straight on the player, so they darken on light themes.
    final ink = sheetIsLight(look) ? const Color(0xFF2E2C2A) : Colors.white;
    final title = TextStyle(color: ink, fontWeight: FontWeight.bold);
    final plus = CircleAvatar(backgroundColor: ink.withOpacity(.12), child: Icon(Icons.add, color: ink));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 30, 16, 8),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Custom', style: title),
          const SizedBox(height: 8),
          Row(children: [
            _round(plus, false, _add),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (var i = 0; i < look.designs.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: GestureDetector(
                        onLongPressStart: (d) => _menu(i, d.globalPosition),
                        child: _round(_thumb(i), look.style == 9 && look.design == i, () => _select(i)),
                      ),
                    ),
                ]),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Text('General', style: title),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              _round(CircleAvatar(backgroundColor: ink.withOpacity(.12), child: Icon(Icons.shuffle, color: ink, size: 18)),
                  look.style == 0, () => _set(() => look.style = 0)),
              for (var i = 1; i <= 6; i++)
                _round(
                    i <= 2
                        ? Stack(fit: StackFit.expand, children: [
                            vinylDisc(look, true, i, widget.accent),
                            if (shineFor(i, look) != null) Image(image: shineFor(i, look)!),
                          ])
                        : vinylDisc(look, true, i, widget.accent),
                    look.style == i, () => _set(() => look.style = i)),
          ]),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            for (var i = 0; i < 4; i++)
              _swatch(
                  [widget.accent, const Color(0xFF333333), const Color(0xFF0A0A0A), const Color(0xFFF0EDE6)][i],
                  look.bg == i,
                  () => _set(() {
                        look.bg = i;
                        look.arm = const [1, 1, 2, 0][i];
                      }),
                  child: i != 0
                      ? null
                      : Builder(builder: (context) {
                          final path = context.watch<PlayerController>().current?.album.coverPath;
                          return DecoratedBox(
                              decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: ArtColor.cachedTheme(path) ?? ArtColor.themeFrom(List.filled(3, widget.accent)))),
                              child: const SizedBox.expand());
                        })),
            _swatch(look.customBg, look.bg == 4, () {
              _set(() => look.bg = 4);
              widget.onTheme();
            }),
            _LedButton(look.led, () => _set(() => look.led = (look.led + 1) % 4)),
          ]),
          const SizedBox(height: 6),
          IconButton(
              onPressed: widget.onClose,
              style: IconButton.styleFrom(
                  backgroundColor: ink.withOpacity(.12), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
              icon: Icon(Icons.keyboard_arrow_down, color: ink.withOpacity(.54))),
        ]),
      ),
    );
  }
}

class VinylThemePanel extends StatefulWidget {
  const VinylThemePanel({super.key, required this.look, required this.onChanged, required this.onClose});
  final VinylLook look;
  final VoidCallback onChanged, onClose;
  @override
  State<VinylThemePanel> createState() => _VinylThemePanelState();
}

class _VinylThemePanelState extends State<VinylThemePanel> {
  static const _w = 40.0;
  late final ScrollController _strip;
  bool _peek = false; // eye button: sheet hidden

  @override
  void initState() {
    super.initState();
    final i = _shades.indexWhere((c) => c.toARGB32() == widget.look.customBg.toARGB32());
    _strip = ScrollController(initialScrollOffset: (i < 0 ? 0 : i) * _w);
  }

  @override
  void dispose() {
    _strip.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    if (_peek) {
      return Align(
        heightFactor: 1,
        alignment: Alignment.bottomRight,
        child: SafeArea(
          child: IconButton(
              onPressed: () => setState(() => _peek = false),
              icon: const Icon(Icons.visibility_off, color: Colors.white)),
        ),
      );
    }
    final light = sheetIsLight(look);
    final sheet = sheetColor(look);
    final ink = light ? const Color(0xFF2E2C2A) : Colors.white;
    Widget round(IconData icon, VoidCallback tap) => GestureDetector(
          onTap: tap,
          child: CircleAvatar(
              radius: 18,
              backgroundColor: light ? Colors.white.withOpacity(.75) : Colors.white.withOpacity(.1),
              child: Icon(icon, size: 20, color: ink)),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(color: sheet, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            round(Icons.close, widget.onClose),
            Expanded(
              child: Text('Player Theme',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: ink, fontSize: 17, fontWeight: FontWeight.bold)),
            ),
            round(Icons.visibility_outlined, () => setState(() => _peek = true)),
          ]),
          const SizedBox(height: 10),
          SizedBox(
            height: 46,
            child: LayoutBuilder(builder: (context, box) {
              return Stack(alignment: Alignment.center, children: [
                SizedBox(
                  height: 34,
                  child: ClipRRect(
                  borderRadius: BorderRadius.circular(17),
                  child: NotificationListener<ScrollUpdateNotification>(
                  onNotification: (n) {
                    final c = _shades[(n.metrics.pixels / _w).round().clamp(0, _shades.length - 1)];
                    if (look.bg != 4 || c != look.customBg) {
                      look.bg = 4;
                      look.customBg = c;
                      widget.onChanged();
                      setState(() {});
                    }
                    return true;
                  },
                  child: ListView.builder(
                    controller: _strip,
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.symmetric(horizontal: (box.maxWidth - _w) / 2),
                    itemExtent: _w,
                    itemCount: _shades.length,
                    itemBuilder: (_, i) => GestureDetector(
                      onTap: () => _strip.animateTo(i * _w,
                          duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
                      child: ColoredBox(color: _shades[i]),
                    ),
                  ),
                ))),
                IgnorePointer(
                  child: Container(
                    width: 40,
                    height: 46,
                    decoration: BoxDecoration(
                        color: look.bg == 4 ? look.customBg : null,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 5)]),
                    padding: const EdgeInsets.all(5),
                    // Rainbow ring; the middle stays open to show the color.
                    child: const CustomPaint(painter: _Wheel()),
                  ),
                ),
              ]);
            }),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Text('Controls', style: TextStyle(color: ink, fontWeight: FontWeight.bold)),
            const Spacer(),
            for (var i = 0; i < 3; i++)
              GestureDetector(
                onTap: () {
                  look.arm = i;
                  widget.onChanged();
                  setState(() {});
                },
                child: Container(
                  width: 32,
                  height: 32,
                  margin: const EdgeInsets.only(left: 14),
                  decoration: BoxDecoration(color: armColors[i], shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: look.arm != i
                      ? null
                      : Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: i == 0 ? Colors.black : Colors.white, width: 2)),
                        ),
                ),
              ),
          ]),
        ]),
      ),
    );
  }
}

class _Wheel extends CustomPainter {
  const _Wheel();
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawCircle(
        rect.center,
        size.width / 2 - 2.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..shader = const SweepGradient(colors: [
            Colors.red,
            Colors.yellow,
            Colors.green,
            Colors.cyan,
            Colors.blue,
            Colors.purple,
            Colors.red,
          ]).createShader(rect));
  }

  @override
  bool shouldRepaint(_Wheel old) => false;
}

class DiscPainter extends CustomPainter {
  DiscPainter(this.loaded, this.style, this.accent, {this.custom = const Color(0xFF030207), this.pattern, this.pattern2, this.segments = 4});
  final Color? pattern2; // splatter rays
  final Color? pattern; // set only for the editor design
  final int segments;
  final Color custom; // style 7: the user's own record color
  final bool loaded;
  final int style;
  final Color accent;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final area = Rect.fromCircle(center: c, radius: r);
    Paint fill(Color col, [double blur = 0]) => Paint()
      ..color = col
      ..maskFilter = blur > 0 ? MaskFilter.blur(BlurStyle.normal, r * blur) : null;
    if (!loaded) {
      canvas.drawCircle(c, r, fill(const Color(0xFF1B1B1B)));
      return;
    }
    final hsl = HSLColor.fromColor(accent);
    final hot = pattern ?? hsl.withSaturation(.95).withLightness(.58).toColor();
    final cream = pattern ?? const Color(0xFFDDB07C);
    canvas.save();
    canvas.clipPath(Path()..addOval(area));
    if (style == 1) {
      canvas.drawCircle(c, r, fill(const Color(0xFF0A0808)));
    } else if (style == 7) {
      canvas.drawCircle(c, r, fill(custom));
    } else if (pattern != null) {
      canvas.drawCircle(c, r, fill(custom.withOpacity(.72)));
    } else if (style != 8) {
      // smoked, see-through pressing: the backdrop shows through
      canvas.drawCircle(c, r, fill(Color.lerp(const Color(0xFF3A3232), accent, .12)!.withOpacity(style == 5 || style == 6 ? .55 : .66)));
    }
    final rnd = Random(11);
    Offset at(double th, double d) => c + Offset(cos(th), sin(th)) * (r * d);
    if (style == 3) {
      // splatter: ragged streaks flung outwards, with loose drops
      final paint = fill(pattern ?? const Color(0xFFF2703C), .003);
      final ray = pattern2;
      if (ray != null) {
        for (var i = 0; i < 70; i++) {
          final th = rnd.nextDouble() * 2 * pi;
          canvas.drawLine(at(th, .4), at(th, .7 + rnd.nextDouble() * .3), fill(ray.withOpacity(.55), .012)
            ..style = PaintingStyle.stroke
            ..strokeWidth = r * (.015 + rnd.nextDouble() * .035));
        }
      }
      for (var i = 0; i < 85; i++) {
        final th = rnd.nextDouble() * 2 * pi;
        final from = .44 + rnd.nextDouble() * .4;
        final len = .08 + rnd.nextDouble() * .3;
        final w = .004 + rnd.nextDouble() * rnd.nextDouble() * .03;
        final left = <Offset>[], right = <Offset>[];
        for (var k = 0; k <= 8; k++) {
          final u = k / 8, d = from + len * u;
          final half = w * sin(pi * (.08 + .84 * u)) * (.45 + rnd.nextDouble() * .75) / d;
          left.add(at(th - half, d));
          right.add(at(th + half, d));
        }
        canvas.drawPath(Path()..addPolygon([...left, ...right.reversed], true), paint);
        canvas.drawCircle(at(th + rnd.nextDouble() * .16 - .08, .46 + rnd.nextDouble() * .52),
            r * (.002 + rnd.nextDouble() * .011), paint);
      }
    } else if (style == 4) {
      // smoke: hazy clouds crossed by thin curling wisps
      final ink = pattern ?? const Color(0xFF0E0A0B);
      for (var i = 0; i < 70; i++) {
        canvas.drawCircle(at(rnd.nextDouble() * 2 * pi, sqrt(rnd.nextDouble())), r * (.05 + rnd.nextDouble() * .1),
            fill((i.isEven ? const Color(0xFF9A9092) : ink).withOpacity(.16), .06));
      }
      for (var i = 0; i < 60; i++) {
        var th = rnd.nextDouble() * 2 * pi, d = .4 + rnd.nextDouble() * .4;
        final path = Path()..moveTo(at(th, d).dx, at(th, d).dy);
        for (var k = 0; k < 3; k++) {
          final mid = at(th + rnd.nextDouble() * .5 - .25, d + .07);
          th += rnd.nextDouble() * .36 - .18;
          d += .06 + rnd.nextDouble() * .06;
          path.quadraticBezierTo(mid.dx, mid.dy, at(th, d).dx, at(th, d).dy);
        }
        canvas.drawPath(path, fill(ink.withOpacity(.14 + rnd.nextDouble() * .2), .004 + rnd.nextDouble() * .012)
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * (.004 + rnd.nextDouble() * .025));
      }
    } else if (style == 5) {
      // colour in colour: a warm pour with rippled edges inside dark clear wax
      for (final (d, o, ph) in const [(.91, .2, .7), (.83, .45, 2.3), (.75, .9, 4.4)]) {
        final path = Path();
        for (var k = 0; k <= 160; k++) {
          final th = k / 160 * 2 * pi;
          final q = at(th, d + .04 * sin(4 * th + ph) + .022 * sin(7 * th - 2 * ph) + .009 * sin(17 * th + ph));
          k == 0 ? path.moveTo(q.dx, q.dy) : path.lineTo(q.dx, q.dy);
        }
        path.close();
        canvas.drawPath(path, fill(cream.withOpacity(o), .014));
        canvas.drawPath(path, fill(const Color(0xFFF6DDB8).withOpacity(o * .5), .008)
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * .016);
      }
    } else if (style == 6) {
      // burst: soft metallic blades fanning out from the middle
      final gold = pattern ?? const Color(0xFFF0C995);
      final cols = <Color>[], stops = <double>[];
      for (final (from, width, o) in const [(.02, .11, .95), (.2, .13, .85), (.39, .09, .9), (.56, .14, 1.0), (.79, .12, .8)]) {
        stops.addAll([from, from + width * .35, from + width * .65, from + width]);
        cols.addAll([gold.withOpacity(0), gold.withOpacity(o), gold.withOpacity(o), gold.withOpacity(0)]);
      }
      canvas.drawCircle(c, r, Paint()..shader = SweepGradient(
          colors: [gold.withOpacity(0), ...cols, gold.withOpacity(0)], stops: [0, ...stops, 1]).createShader(area));
    }
    if (style == 10) {
      // soft fans of the pattern color
      final cols = <Color>[], stops = <double>[];
      for (var i = 0; i < segments; i++) {
        for (final (at, o) in const [(0.0, 0.0), (.18, 1.0), (.42, 1.0), (.6, 0.0)]) {
          stops.add((i + at) / segments);
          cols.add(cream.withOpacity(o));
        }
      }
      canvas.drawCircle(c, r, Paint()..shader = SweepGradient(colors: [...cols, cols.first], stops: [...stops, 1]).createShader(area));
    }
    final groove = Paint()..style = PaintingStyle.stroke;
    for (var d = .47; d < .965; d += .0065) {
      final n = rnd.nextDouble();
      groove
        ..strokeWidth = .5 + n * .6
        ..color = n > .5 ? Colors.white.withOpacity((n - .5) * .13) : Colors.black.withOpacity(.06 + n * .3);
      canvas.drawCircle(c, r * d, groove);
    }
    for (final d in const [.46, .66, .82, .965]) {
      canvas.drawCircle(c, r * d, groove..strokeWidth = r * .007..color = Colors.black.withOpacity(.28));
    }
    canvas.restore();
    canvas.drawCircle(c, r - 1, groove
      ..strokeWidth = 2
      ..color = Colors.white.withOpacity(.16));
  }

  @override
  bool shouldRepaint(DiscPainter old) => old.loaded != loaded || old.style != style || old.accent != accent || old.custom != custom || old.pattern != pattern || old.pattern2 != pattern2 || old.segments != segments;
}

/// Pivot at (305,117); angle 0 = straight down, positive = towards the record.
class ArmPainter extends CustomPainter {
  ArmPainter(this.angle, this.s, {this.tone = 2, this.glow, this.plateOnly = false});
  final double angle, s;
  final int tone; // 0 white, 1 dark grey, 2 black
  final Color? glow; // LED under the needle tip
  final bool plateOnly; // the platform (under the record) or the arm (over it)

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(s);
    canvas.translate(305, 117);
    final i = tone.clamp(0, 2);
    final light = i == 0;
    final base = armColors[i];
    final hi = Color.lerp(base, Colors.white, light ? .8 : .12)!;
    final lo = Color.lerp(base, Colors.black, light ? .12 : .45)!;
    final shade = Colors.black.withOpacity(light ? .2 : .38);
    Paint soft(double blur, Color c) => Paint()
      ..color = c
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
    Paint line(double w, Color c) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..color = c;

    if (plateOnly) {
    // Rest plate, embossed into the background: dark rim with a lit inner lip.
    final plate = RRect.fromLTRBR(-45, -49, 52, 94, const Radius.circular(48));
    canvas.drawRRect(plate.shift(const Offset(-2, 3)), line(4, shade)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
    canvas.drawRRect(plate, Paint()..color = Colors.white.withOpacity(light ? .3 : .05));
    canvas.drawRRect(plate, line(1.1, Colors.black.withOpacity(light ? .32 : .5)));
    canvas.drawRRect(plate.deflate(2.2), line(1, Colors.white.withOpacity(light ? .95 : .09)));
    // Round seat with a pointed notch at the lower left.
    final seat = Path()
      ..moveTo(-15, 43)
      ..lineTo(-43, 8)
      ..arcTo(Rect.fromCircle(center: const Offset(2, 0), radius: 46), 2.965, 5.266, false);
    canvas.drawPath(seat.shift(const Offset(0, 1.5)), line(2, shade)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
    canvas.drawPath(seat, line(1, Colors.white.withOpacity(light ? .9 : .1)));
      return;
    }

    canvas.rotate(angle);
    canvas.translate(22, 0); // the tube sits right of the pivot block's centre
    // A block, or with [round] a cylinder lit along its middle.
    void part(double x, double y, double w, double h, [double r = 4, bool round = false]) {
      final rect = Rect.fromLTWH(x, y, w, h);
      final b = RRect.fromRectAndRadius(rect, Radius.circular(r));
      canvas.drawRRect(b.shift(const Offset(-5, 8)), soft(6, shade));
      canvas.drawRRect(
          b,
          Paint()
            ..shader = LinearGradient(
              begin: round ? Alignment.centerLeft : Alignment.topLeft,
              end: round ? Alignment.centerRight : Alignment.bottomRight,
              colors: round ? [lo, hi, base, lo] : [hi, base, base, lo],
              stops: const [0, .35, .65, 1],
            ).createShader(rect));
      canvas.drawRRect(b, line(.6, Colors.white.withOpacity(light ? .9 : .1)));
    }

    // Tube: brushed silver, or black on the black arm.
    const tube = Rect.fromLTWH(-5.5, 44, 11, 228);
    canvas.drawRect(tube.shift(const Offset(-10, 10)), soft(5, shade));
    canvas.drawRect(
        tube,
        Paint()
          ..shader = LinearGradient(
            colors: i == 2
                ? const [Color(0xFF0C0C0C), Color(0xFF151515), Color(0xFF2C2C2C), Color(0xFF151515), Color(0xFF080808)]
                : const [Color(0xFF6E6E72), Color(0xFFBDBDC0), Color(0xFFFAFAFC), Color(0xFF9C9CA0), Color(0xFF5E5E62)],
            stops: const [0, .25, .45, .75, 1],
          ).createShader(tube));

    part(-42, -37, 29, 18, 3, true); // counterweight stub
    part(-45, -23, 36, 49, 5); // pivot block
    // raised band across the block
    const band = Rect.fromLTWH(-44, -13, 34, 11);
    canvas.drawRect(
        band,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [lo, hi, base],
          ).createShader(band));
    part(-9, -12, 19, 38, 4); // side cheek
    part(-8, 25, 16, 27, 2, true); // neck
    part(-7.5, 266, 15, 19, 2, true); // collars
    part(-10, 282, 20, 17, 2, true);

    canvas.translate(0, 294);
    canvas.rotate(.52);
    // LED under the tip: a wide dim halo and a soft lit rim just past the end.
    // Drawn before the head shell so the shell covers the rest of it.
    final led = glow;
    // The light nearest the tip leans a little towards cyan.
    Color? near;
    if (led != null) {
      final h = HSLColor.fromColor(led);
      near = h.withHue((h.hue - 20) % 360).withLightness(.62).toColor();
      if (i == 2) {
        // Black arm: the wider, softer halo.
        const tip = Offset(0, 52);
        final halo = Color.lerp(led, const Color(0xFF203C50), .3)!;
        canvas.drawCircle(
            tip,
            72,
            Paint()
              ..shader = ui.Gradient.radial(tip, 72, [
                for (final a in const [.55, .52, .42, .33, .25, .16, .06, 0.0]) halo.withOpacity(a)
              ], const [0, .13, .3, .4, .53, .67, .87, 1]));
      } else {
        canvas.drawCircle(const Offset(-4, 50), 30, soft(20, led.withOpacity(light ? .28 : .45)));
        canvas.drawCircle(const Offset(-3, 55), 11, soft(7, led.withOpacity(light ? .3 : .45)));
      }
      canvas.drawLine(const Offset(-8, 55), const Offset(2, 55.5), line(3, near.withOpacity(.9))..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4));
    }
    canvas.drawLine(const Offset(10, 36), const Offset(27, 38), line(4.5, Color.lerp(base, Colors.white, .06)!)); // stylus pin
    part(-14, 0, 28, 55, 8); // head shell
    if (near != null) {
      // light spilling up onto the end of the shell
      const end = Rect.fromLTWH(-14, 34, 28, 21);
      canvas.save();
      canvas.clipRRect(RRect.fromLTRBR(-14, 0, 14, 55, const Radius.circular(8)));
      canvas.drawRect(
          end,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [near.withOpacity(.24), near.withOpacity(.08), near.withOpacity(0)],
              stops: const [0, .45, 1],
            ).createShader(end));
      canvas.restore();
    }
    // slot running in from the end of the shell
    canvas.drawLine(const Offset(0, 45), const Offset(0, 54.5), line(2.6, Colors.black.withOpacity(.45)));
    canvas.drawLine(const Offset(-1.7, 45), const Offset(-1.7, 54.5), line(.8, Colors.white.withOpacity(.14)));
  }

  @override
  bool shouldRepaint(ArmPainter old) => old.angle != angle || old.s != s || old.tone != tone || old.glow != glow || old.plateOnly != plateOnly;
}

/// Round LED button; each tap cross-fades to the next colour in 300 ms.
class _LedButton extends StatefulWidget {
  const _LedButton(this.led, this.onTap);
  final int led;
  final VoidCallback onTap;
  @override
  State<_LedButton> createState() => _LedButtonState();
}

class _LedButtonState extends State<_LedButton> with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 300), value: 1);
  late int _from = widget.led.clamp(0, 3);

  @override
  void didUpdateWidget(_LedButton old) {
    super.didUpdateWidget(old);
    // The look object is shared, so compare against what was last drawn.
    if (widget.led != old.led) {
      _from = old.led.clamp(0, 3);
      _fade.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: widget.onTap,
        child: CustomPaint(
          size: const Size.square(40),
          painter: _BulbPainter(_from, widget.led.clamp(0, 3), CurvedAnimation(parent: _fade, curve: Curves.easeInOut)),
        ),
      );
}

class _BulbPainter extends CustomPainter {
  _BulbPainter(this.from, this.to, this.t) : super(repaint: t);
  final int from, to; // 0 off, 1 red, 2 blue, 3 purple
  final Animation<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    _draw(canvas, size, from);
    final all = (Offset.zero & size).inflate(4);
    canvas.saveLayer(all, Paint()..color = Colors.white.withOpacity(t.value.clamp(0.0, 1.0)));
    _draw(canvas, size, to);
    canvas.restore();
  }

  /// Every state is the purple button from the reference with its hue turned.
  Color _tone(int led, Color purple) {
    final h = HSLColor.fromColor(purple);
    if (led == 0) return h.withSaturation(0).toColor();
    final hue = led == 1 ? 6.0 : (led == 2 ? 215.0 : h.hue);
    return h.withHue((hue + (led == 3 ? 0 : (h.hue - 280) * .4)) % 360).toColor();
  }

  void _draw(Canvas canvas, Size size, int led) {
    final d = size.width, c = size.center(Offset.zero);
    final disc = Offset.zero & size;
    Color k(int v) => _tone(led, Color(v));
    // Light pooling at the upper left, a shadow at the lower right.
    canvas.drawCircle(
        c,
        d / 2,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-.6, -.38),
            radius: .85,
            colors: [k(0xFF7A1878), k(0xFF5C1484), k(0xFF3E1452), k(0xFF2A1236)],
            stops: const [0, .35, .7, 1],
          ).createShader(disc));
    canvas.drawCircle(
        c,
        d / 2,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(.4, .45),
            radius: .45,
            colors: [k(0xFF1C1422), k(0xFF1C1422).withOpacity(0)],
          ).createShader(disc));
    canvas.drawCircle(c, d / 2 - d * .015, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = d * .03
      ..color = k(0xFF7A2A90).withOpacity(.28));

    // All measures are fractions of the button's width, taken from the picture.
    Offset p(double x, double y) => c + Offset(x * d, (y - .022) * d);
    final icon = Path()
      ..addOval(Rect.fromCircle(center: p(0, 0), radius: .126 * d))
      ..moveTo(p(-.052, -.115).dx, p(-.052, -.115).dy)
      ..lineTo(p(-.052, -.170).dx, p(-.052, -.170).dy)
      ..quadraticBezierTo(p(-.052, -.198).dx, p(-.052, -.198).dy, p(-.024, -.198).dx, p(-.024, -.198).dy)
      ..lineTo(p(.024, -.198).dx, p(.024, -.198).dy)
      ..quadraticBezierTo(p(.052, -.198).dx, p(.052, -.198).dy, p(.052, -.170).dx, p(.052, -.170).dy)
      ..lineTo(p(.052, -.115).dx, p(.052, -.115).dy);
    for (final (x1, y1, x2, y2) in const [
      (-.193, .0, -.236, .0), (.193, .0, .236, .0), (.0, .195, .0, .235),
      (-.137, -.137, -.167, -.167), (.137, -.137, .167, -.167), (-.137, .137, -.167, .167), (.137, .137, .167, .167),
    ]) {
      icon
        ..moveTo(p(x1, y1).dx, p(x1, y1).dy)
        ..lineTo(p(x2, y2).dx, p(x2, y2).dy);
    }
    Paint pen(Color color, double w) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * d
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    if (led != 0) {
      canvas.drawPath(icon, pen(k(0xFF8A1CF0), .075)..maskFilter = MaskFilter.blur(BlurStyle.normal, d * .045));
    }
    canvas.drawPath(icon, pen(led == 0 ? const Color(0xFF808080) : k(0xFFFCF6FF), .038));
  }

  @override
  bool shouldRepaint(_BulbPainter old) => old.from != from || old.to != to;
}
