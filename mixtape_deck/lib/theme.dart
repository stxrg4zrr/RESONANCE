import 'package:flutter/material.dart';

const kBlack = Color(0xFF000000);
const kCard = Color(0xFF181818);
const kChip = Color(0xFF1B1B1C);
const kPill = Color(0xC22C2C2E);

/// The grey tint of the bottom bar, its "+" button and the selection buttons.
const kDeckPill = Color(0xD9262626);
const kGreen = Color(0xFF00E676);
const kMuted = Color(0xFF9A9A9A);
const kRowMuted = Color(0xFFB1B1B1);
const kTopIcon = Color(0xFFB1B1B3);
const kAmber = Color(0xFFE8A33D);

/// Resonance blue (Daybreak Blue 6). The default app color.
const kResonanceBlue = Color(0xFF1890FF);

/// Pin button of a swiped row (Daybreak Blue 7, a step darker than the play
/// tile so the two tiles read as a pair, like Tape Eater's two-tone tiles).
const kPinTileBlue = Color(0xFF096DD9);

/// The app color (orange by default). Everything that used to be orange reads
/// these, so changing the color recolors the whole app.
///
/// The picked color is stored exactly as chosen. [main] / [chip] are the
/// "safe" versions of it: very dark or very light picks are nudged so text and
/// icons stay readable on the app's black background.
class Accent {
  /// The old "Classic" cassette orange (still in the color picker).
  static const int orangeValue = 0xFFFF5500;
  static const Color _orangeChip = Color(0xFFE05A30);

  /// The color the app starts with: Resonance blue #1890FF.
  static const int defaultValue = 0xFF1890FF;

  static Color _picked = const Color(defaultValue);
  static Color _main = _derive(const Color(defaultValue)).$1;
  static Color _chip = _derive(const Color(defaultValue)).$2;

  /// The color exactly as picked in Settings.
  static Color get picked => _picked;
  static Color get main => _main;
  static Color get chip => _chip;

  /// Fill of the pin tile on swiped rows: a darker step of the app color.
  static Color get pinTile {
    if (_picked.toARGB32() == defaultValue) return kPinTileBlue;
    final h = HSLColor.fromColor(_main);
    return h.withLightness((h.lightness - 0.10).clamp(0.2, 0.9).toDouble()).toColor();
  }
  static bool get isOrange => _picked.toARGB32() == orangeValue;

  static (Color, Color) _derive(Color c) {
    if (c.toARGB32() == orangeValue) {
      return (const Color(orangeValue), _orangeChip);
    }
    // The default blue is used exactly as is, so tabs, play buttons and
    // accents all show #1890FF.
    if (c.toARGB32() == defaultValue) return (c, c);
    final h = HSLColor.fromColor(c);
    final main = h
        .withLightness(h.lightness.clamp(0.42, 0.80).toDouble())
        .toColor();
    final chip = h
        .withLightness(h.lightness.clamp(0.36, 0.72).toDouble())
        .withSaturation((h.saturation * 0.94).clamp(0.0, 1.0).toDouble())
        .toColor();
    return (main, chip);
  }

  static void set(Color c) {
    _picked = c;
    final d = _derive(c);
    _main = d.$1;
    _chip = d.$2;
  }
}

Color get kOrange => Accent.main;
Color get kChipOrange => Accent.chip;
Color get kOrangeSoft => Accent.main.withAlpha(0x33);

/// Marks every widget dirty so a new app color shows everywhere at once.
void rebuildWholeApp() {
  void visit(Element e) {
    e.markNeedsBuild();
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
}

/// Font used by the playlist / menu screens (bundled in assets/fonts).
const String kPoppins = 'Poppins';

/// Playlist theme colors (stored as ints).
const kPlaylistColorValues = <int>[
  0xFFE8A33D, // amber
  0xFFFF5500, // cassette orange
  0xFF00E676, // neon green
  0xFFB388FF, // purple
  0xFFFF5252, // red
  0xFF40C4FF, // blue
  0xFFFFD740, // yellow
  0xFFFF80AB, // pink
  0xFF1DE9B6, // teal
  0xFFFFFFFF, // white
  0xFFC6FF00, // lime
  0xFF18FFFF, // cyan
  0xFF7C4DFF, // indigo
  0xFFFF6E40, // coral
];

ThemeData buildTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    textTheme: base.textTheme
        .apply(fontFamily: kPoppins, bodyColor: Colors.white, displayColor: Colors.white),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: kPoppins),
    scaffoldBackgroundColor: kBlack,
    colorScheme: ColorScheme.dark(
      primary: kOrange,
      onPrimary: Colors.black,
      secondary: kGreen,
      surface: kCard,
      onSurface: Colors.white,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: kBlack,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: kCard,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: kCard,
      contentTextStyle: TextStyle(color: Colors.white),
      behavior: SnackBarBehavior.floating,
    ),
  );
}
