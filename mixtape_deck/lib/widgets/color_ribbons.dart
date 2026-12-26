import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../palettes.dart';
import '../theme.dart';

/// App color picker. Instead of a grid of circles the colors are laid out as
/// "ribbons": one rounded strip per color family (Mint & Teal, Aqua, Blue ...),
/// every strip sorted from its darkest shade to its lightest, like a paint
/// swatch fan. The picked shade swells open and shows a check mark; the rest
/// squeeze together to make room.
class ColorRibbons extends StatelessWidget {
  const ColorRibbons({super.key, required this.onPick});

  final ValueChanged<Color> onPick;

  @override
  Widget build(BuildContext context) {
    final picked = Accent.picked.toARGB32();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Preview(color: Accent.picked),
        const SizedBox(height: 18),
        // Magenta at the top ... Classic at the bottom
        for (final f in colorFamilies().reversed)
          _Ribbon(
            title: f.name,
            colors: f.colors,
            pickedValue: picked,
            onPick: onPick,
          ),
        _Ribbon(
          title: 'Classic',
          colors: const [kOrangeAccent],
          pickedValue: picked,
          onPick: onPick,
        ),
      ],
    );
  }
}

/// Small header showing the color that is on right now, with a soft glow.
class _Preview extends StatelessWidget {
  const _Preview({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    final fg = color.computeLuminance() > 0.5 ? Colors.black87 : Colors.white;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white12),
        gradient: LinearGradient(
          colors: [color, Color.lerp(color, kCard, 0.85)!],
        ),
      ),
      child: Row(
        children: [
          Text('Your color',
              style: TextStyle(
                  color: fg, fontWeight: FontWeight.w700, fontSize: 15)),
          const Spacer(),
          Text(hexOf(color),
              style: TextStyle(
                  color: fg.withAlpha(220),
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                  fontSize: 13)),
        ],
      ),
    );
  }
}

class _Ribbon extends StatelessWidget {
  const _Ribbon({
    required this.title,
    required this.colors,
    required this.pickedValue,
    required this.onPick,
  });

  final String title;
  final List<Color> colors;
  final int pickedValue;
  final ValueChanged<Color> onPick;

  static const double _height = 54;
  // How many times wider the picked shade is than the others.
  static const double _swell = 2.6;

  @override
  Widget build(BuildContext context) {
    final sel = colors.indexWhere((c) => c.toARGB32() == pickedValue);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(title,
                style: TextStyle(
                    color: sel >= 0 ? Colors.white : kMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.6)),
          ),
          LayoutBuilder(builder: (context, c) {
            final n = colors.length;
            final w = c.maxWidth - 2; // inside the 1px border
            final unit = sel >= 0 ? w / (n - 1 + _swell) : w / n;
            return Container(
              height: _height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: Colors.white12),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Row(
                  children: [
                    for (var i = 0; i < n; i++)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onPick(colors[i]);
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOutCubic,
                          width: i == sel ? unit * _swell : unit,
                          height: _height,
                          color: colors[i],
                          alignment: Alignment.center,
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 200),
                            opacity: i == sel ? 1 : 0,
                            child: Icon(
                              Icons.check_rounded,
                              size: 26,
                              color: colors[i].computeLuminance() > 0.5
                                  ? Colors.black87
                                  : Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
