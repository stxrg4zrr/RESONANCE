import 'package:flutter/material.dart';

import 'theme.dart';


const Color kOrangeAccent = Color(Accent.orangeValue);

/// One family of app colors (Dust Red, Volcano, ...), sorted from the darkest
/// shade to the lightest.
class ColorFamily {
  const ColorFamily(this.name, this.colors);
  final String name;
  final List<Color> colors;
}

/// The palette the app colors come from: 12 families x 10 shades, each listed
/// light (shade 1) -> dark (shade 10) exactly like the palette sheet.
const List<(String, List<int>)> _palette = [
  ('Dust Red', [0xFFFFF1F0, 0xFFFFCCC7, 0xFFFFA39E, 0xFFFF7875, 0xFFFF4D4F, 0xFFF5222D, 0xFFCF1322, 0xFFA8071A, 0xFF820014, 0xFF5C0011]),
  ('Volcano', [0xFFFFF2E8, 0xFFFFD8BF, 0xFFFFBB96, 0xFFFF9C6E, 0xFFFF7A45, 0xFFFA541C, 0xFFD4380D, 0xFFAD2102, 0xFF871400, 0xFF610B00]),
  ('Sunset Orange', [0xFFFFF7E6, 0xFFFFE7BA, 0xFFFFD591, 0xFFFFC069, 0xFFFFA940, 0xFFFA8C16, 0xFFD46B08, 0xFFAD4E00, 0xFF873800, 0xFF612500]),
  ('Calendula Gold', [0xFFFFFBE6, 0xFFFFF1B8, 0xFFFFE58F, 0xFFFFD666, 0xFFFFC53D, 0xFFFAAD14, 0xFFD48806, 0xFFAD6800, 0xFF874D00, 0xFF613400]),
  ('Sunrise Yellow', [0xFFFEFFE6, 0xFFFFFFB8, 0xFFFFFB8F, 0xFFFFF566, 0xFFFFEC3D, 0xFFFADB14, 0xFFD4B106, 0xFFAD8B00, 0xFF876800, 0xFF614700]),
  ('Lime', [0xFFFCFFE6, 0xFFF4FFB8, 0xFFEAFF8F, 0xFFD3F261, 0xFFBAE637, 0xFFA0D911, 0xFF7CB305, 0xFF5B8C00, 0xFF3F6600, 0xFF254000]),
  ('Polar Green', [0xFFF6FFED, 0xFFD9F7BE, 0xFFB7EB8F, 0xFF95DE64, 0xFF73D13D, 0xFF52C41A, 0xFF389E0D, 0xFF237804, 0xFF135200, 0xFF092B00]),
  ('Cyan', [0xFFE6FFFB, 0xFFB5F5EC, 0xFF87E8DE, 0xFF5CDBD3, 0xFF36CFC9, 0xFF13C2C2, 0xFF08979C, 0xFF006D75, 0xFF00474F, 0xFF002329]),
  ('Daybreak Blue', [0xFFE6F7FF, 0xFFBAE7FF, 0xFF91D5FF, 0xFF69C0FF, 0xFF40A9FF, 0xFF1890FF, 0xFF096DD9, 0xFF0050B3, 0xFF003A8C, 0xFF002766]),
  ('Geek Blue', [0xFFF0F5FF, 0xFFD6E4FF, 0xFFADC6FF, 0xFF85A5FF, 0xFF597EF7, 0xFF2F54EB, 0xFF1D39C4, 0xFF10239E, 0xFF061178, 0xFF030852]),
  ('Golden Purple', [0xFFF9F0FF, 0xFFEFDBFF, 0xFFD3ADF7, 0xFFB37FEB, 0xFF9254DE, 0xFF722ED1, 0xFF531DAB, 0xFF391085, 0xFF22075E, 0xFF120338]),
  ('Magenta', [0xFFFFF0F6, 0xFFFFD6E7, 0xFFFFADD2, 0xFFFF85C0, 0xFFF759AB, 0xFFEB2F96, 0xFFC41D7F, 0xFF9E1068, 0xFF780650, 0xFF520339]),
];

List<ColorFamily>? _cache;

/// All palette families, each sorted dark -> light.
List<ColorFamily> colorFamilies() {
  return _cache ??= [
    for (final f in _palette)
      ColorFamily(f.$1, [for (final v in f.$2.reversed) Color(v)]),
  ];
}

String hexOf(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
