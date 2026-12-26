import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../theme.dart';

/// The Nightcore switch of the Now Playing screen (three sparkle stars).
///
/// Off: grey stars. On: the stars turn the app colour, pop in one after the
/// other with a little burst of sparkles, then keep twinkling softly with a
/// glow while Nightcore plays. Tap = Nightcore on/off, hold = Audiomod screen.
class NightcoreButton extends StatefulWidget {
  const NightcoreButton({
    super.key,
    required this.on,
    required this.onTap,
    this.onLongPress,
    this.size = 32,
  });

  final bool on;
  final VoidCallback onTap;
  final VoidCallback? onLongPress; // hold the star = open the Audiomod screen
  final double size;

  @override
  State<NightcoreButton> createState() => _NightcoreButtonState();
}

class _NightcoreButtonState extends State<NightcoreButton>
    with TickerProviderStateMixin {
  late final AnimationController _level = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
      value: widget.on ? 1 : 0); // grey <-> app colour
  late final AnimationController _pop = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
      value: 1); // one-shot "stars appear + burst"
  late final AnimationController _loop =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));

  @override
  void initState() {
    super.initState();
    if (widget.on) _loop.repeat();
  }

  @override
  void didUpdateWidget(NightcoreButton old) {
    super.didUpdateWidget(old);
    if (widget.on == old.on) return;
    if (widget.on) {
      _level.forward();
      _pop.forward(from: 0);
      _loop.repeat();
    } else {
      _level.reverse();
      _pop.value = 1;
      _loop.stop();
    }
  }

  @override
  void dispose() {
    _level.dispose();
    _pop.dispose();
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final box = widget.size + 18; // comfortable tap area
    return Semantics(
      button: true,
      toggled: widget.on,
      label: 'Nightcore',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                HapticFeedback.mediumImpact();
                widget.onLongPress!();
              },
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: SizedBox(
              width: box,
              height: box,
              child: CustomPaint(
                painter: _StarsPainter(
                  level: _level,
                  pop: _pop,
                  loop: _loop,
                  accent: kOrange,
                  size: widget.size,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Star {
  const _Star(this.pts, this.cx, this.cy, this.phase, this.delay);
  final List<double> pts;
  final double cx, cy, phase, delay;
}

// Traced from the star picture (x,y pairs in a 352 x 311 box).
const _bigPts = <double>[214,296,213.5,293.8,213.5,290.3,213.5,286.8,213.5,283.3,213.2,279.8,212.5,276.4,212.5,272.9,212.5,269.4,211.5,266.1,211.5,262.5,211.3,259,210.5,255.7,210.4,252.2,209.5,248.8,209,245.4,208.5,242,207.5,238.7,206.6,235.4,205.7,232.1,205.1,228.6,203.9,225.4,202.8,222.1,201.5,218.9,200.4,215.6,199,212.5,197.4,209.3,195.8,206.2,194.3,203,192.4,200.2,190.6,197.1,188.7,194.2,186.5,191.5,184.3,188.8,181.9,186.3,179.9,183.4,177.4,180.9,174.5,179,172,176.5,169.3,174.4,166.4,172.5,163.5,170.5,160.6,168.5,157.5,167,154.3,165.4,151.2,163.8,148,162.7,144.7,161.5,141.4,160.4,138.1,159.5,134.8,158.5,131.5,157.6,128.2,156.8,124.7,156.5,121.4,155.6,117.8,155.5,114.5,154.5,111,154.5,107.7,153.5,104.2,153.5,100.6,153.4,97.3,152.5,93.8,152.5,90.3,152.3,86,152,89.6,151.7,92.7,150.5,96.3,150.5,99.8,150.5,103.1,149.6,106.6,149.5,110.1,149.2,113.5,148.5,117,148.3,120.3,147.5,123.6,146.6,127.1,146.3,130.5,145.4,133.8,144.4,137,143.3,140.3,142.1,143.6,141,146.7,139.4,149.8,137.8,153,136.3,156,134.7,158.9,132.7,162.1,131.3,164.7,128.9,167.6,126.9,170.5,125,173,122.5,175.5,120,178,117.5,180.5,115,183,112.5,185.4,109.9,187.4,107.1,189.3,104.2,191.2,101.3,193.5,98.6,195,95.5,196.9,92.6,198.5,89.5,199.6,86.2,201.3,83.1,202.5,79.9,203.9,76.7,205,73.4,206.2,70.2,206.8,66.8,207.6,63.4,208.5,60.1,209.5,56.8,210.1,53.4,210.5,49.9,211.4,46.6,211.5,43.1,212.4,39.8,212.5,36.3,212.8,32.8,213.5,29.4,213.5,25.9,213.5,22.4,214.5,19.1,214.5,15.5,214.5,12,214.5,8.5,215.7,5.3,216,2,216.4,6.6,216.5,10.1,216.5,13.6,216.5,17.1,217.5,20.4,217.5,24,217.6,27.5,218.5,30.8,218.5,34.3,219.1,37.7,219.5,41.2,219.6,44.7,220.5,48,221,51.4,221.5,54.8,222.5,58.2,223.4,61.5,224.2,64.8,224.8,68.2,226,71.5,227.2,74.7,228.5,78,229.8,81.2,231,84.4,232.5,87.6,234.2,90.6,236,93.6,237.9,96.5,239.5,99.6,241.8,102.3,243.7,105.2,246.1,107.7,248.1,110.6,250.6,113.1,253.1,115.6,255.6,118.1,258.1,120.6,260.9,122.6,263.5,124.9,266.4,126.9,269.2,128.8,272.1,130.8,275.1,132.6,278.1,134.4,281.3,135.8,284.4,137.5,287.7,138.6,290.8,140.2,294,141.5,297.3,142.5,300.6,143.5,303.9,144.5,307.2,145.5,310.6,146.1,314,146.7,317.3,147.5,320.7,148.1,324.2,148.5,327.6,149.1,331,149.5,334.5,149.6,337.8,150.5,341.4,150.5,344.9,150.5,350,152,347.6,152.3,344.1,152.5,340.6,152.5,337,152.5,333.5,152.5,330.2,153.5,326.7,153.5,323.1,153.5,319.8,154.5,316.3,154.5,312.8,154.8,309.5,155.5,306.1,156.3,302.6,156.6,299.3,157.5,296,158.5,292.7,159.4,289.4,160.4,286.1,161.5,282.9,162.8,279.6,163.9,276.5,165.5,273.4,167.1,270.5,169,267.3,170.6,264.5,172.5,261.6,174.5,258.9,176.6,256,178.7,253.5,181,251,183.5,248.5,186,246,188.5,243.5,191,241.6,193.9,239.4,196.7,237.5,199.6,235.5,202.4,233.6,205.3,232,208.5,230.5,211.6,228.9,214.7,227.5,217.9,226.2,221.1,225.1,224.4,223.9,227.6,222.7,230.9,222.1,234.3,221.4,237.7,220.5,241,219.6,244.3,219.4,247.8,218.5,251.1,218.5,254.7,217.5,258,217.5,261.5,216.8,264.9,216.5,268.4,216.5,271.9,216.4,275.4,215.5,278.7,215.5,282.3,215.5,285.8,215.5,289.3,215.5,292.8];
const _midPts = <double>[61,130,60.7,127.3,59.6,125.5,59.5,123.2,59.5,121,58.7,119,58.5,116.7,58.1,114.6,57.5,112.5,56.9,110.4,56.4,108.2,55.4,106.2,54.4,104.2,53.4,102.2,52.4,100.2,51.4,98.2,50,96.5,49,94.5,47.4,92.9,45.8,91.3,44.3,89.8,42.7,88.2,41.1,86.6,39.2,85.4,37.5,84,35.5,83,33.7,81.6,31.6,81.1,29.6,80.1,27.5,79.4,25.5,78.5,23.5,77.6,21.3,77.4,19.2,76.5,17,76.5,14.9,75.7,12.7,75.5,10.5,75.5,8.2,75.4,6.4,74.3,4.1,74.2,1,74,3.2,73.8,5.5,73.8,7.7,73.6,9.9,73.3,12,72.5,14.2,72.5,16.4,72.1,18.5,71.5,20.6,70.9,22.7,70.5,24.8,69.8,26.8,68.8,28.8,67.8,31,67.3,32.7,65.9,34.7,64.9,36.6,63.8,38.2,62.3,40.2,61.2,41.8,59.7,43.4,58.1,45,56.5,46.6,54.9,47.7,53,49.1,51.3,50.2,49.3,51.5,47.5,52.5,45.6,53.5,43.6,54.5,41.6,55.4,39.6,56,37.5,56.6,35.3,57.4,33.3,57.7,31.1,58.5,29,58.5,26.8,59.4,24.7,59.5,22.5,59.5,20.3,60.3,18.2,60.8,16.1,60.8,13.9,61,12,61.2,15.4,61.4,17.7,62.4,19.6,62.5,21.8,62.5,24.1,62.8,26.2,63.5,28.3,63.6,30.6,64.4,32.6,64.6,34.8,65.5,36.9,66.3,38.9,66.7,41.1,67.7,43.1,68.7,45.1,69.7,47.1,70.7,49.1,71.7,51.1,73.2,52.7,74.5,54.5,75.8,56.3,77.4,57.9,79,59.5,80.6,61,82.5,62.1,84.3,63.4,86.2,64.6,88.1,65.7,90.1,66.7,92.1,67.7,94.1,68.5,96.1,69.4,98.1,70.4,100.4,70.6,102.4,71.4,104.6,71.5,106.7,72.2,108.9,72.5,111.2,72.5,113,73.6,115.2,73.8,117.5,73.8,121,74,119.2,74.2,116.9,74.2,114.7,74.2,112.5,74.5,110.5,75.4,108.2,75.5,106,75.5,103.8,75.8,101.7,76.5,99.5,76.6,97.4,77.4,95.2,77.6,93.2,78.6,91.2,79.5,89.1,80.2,87.1,81.2,85.2,82.2,83.2,83.3,81.6,84.9,79.7,85.9,78,87.5,76.4,89.1,74.9,90.6,73.5,92.4,72.3,94.2,70.8,95.9,69.7,97.9,68.8,99.9,67.8,101.9,66.8,103.8,65.8,105.8,65.3,108,64.5,110.1,63.7,112.1,63.4,114.3,62.6,116.4,62.5,118.6,62.5,120.8,61.7,122.9,61.5,125.1,61.3,127.3];
const _smallPts = <double>[98,308,97.8,305.8,97.7,304.1,97.5,302.3,97.5,300.6,97.5,298.8,96.8,297.2,96.5,295.5,96.5,293.8,95.8,292.2,95.5,290.5,95.2,288.8,94.5,287.2,94,285.5,93.3,283.9,92.5,282.4,91.6,280.9,90.9,279.3,90.1,277.7,89,276.4,88.2,274.9,87.1,273.6,85.8,272.3,84.6,271.1,83.3,269.8,82,268.7,80.5,267.9,79.1,266.8,77.5,266,76,265.3,74.4,264.5,72.9,263.6,71.3,262.9,69.7,262.5,67.9,262.3,66.4,261.6,64.6,261.4,63,260.7,61.3,260.5,59.6,260.5,57.8,260.5,56,260.5,54.4,259.9,53,259,55.3,258.5,57.1,258.5,58.8,258.5,60.6,258.5,62.3,258.2,63.9,257.5,65.6,257.4,67.2,256.6,68.9,256.5,70.5,256,72.1,255.2,73.7,254.5,75.4,254.1,76.7,252.9,78.3,252.2,79.8,251.4,81.2,250.3,82.4,249.1,84,248.3,85.3,247.2,86.4,245.8,87.2,244.3,88.5,243,89.7,241.8,90.6,240.3,91.6,238.9,92.5,237.4,93.4,235.9,94.1,234.3,94.8,232.7,95.5,231.1,95.6,229.4,96.4,227.9,96.5,226.1,97,224.5,97.5,222.8,97.5,221.1,98,219.4,98.5,217.8,98.7,216,98.8,214.3,99,212,99.2,214.1,99.4,215.8,100.4,217.2,100.5,219,100.5,220.7,100.5,222.5,100.8,224.2,101.5,225.8,101.6,227.5,102.3,229.1,102.5,230.8,103,232.5,103.7,234,104.5,235.6,105.4,237.1,106.1,238.7,106.8,240.3,107.6,241.8,108.7,243.2,109.9,244.4,111.2,245.7,112.4,246.9,113.7,248.2,114.9,249.4,116.3,250.4,117.8,251.3,119.2,252.4,120.7,253.2,122,254.3,123.8,254.6,125.3,255.4,127,255.7,128.6,256.4,130.3,256.9,131.9,257.5,133.6,257.6,135.2,258.4,136.9,258.5,138.7,258.5,140.4,258.5,142.2,258.6,143,259,142,260.5,140.3,260.5,138.5,260.5,136.8,260.5,135,260.5,133.4,261.1,131.7,261.5,130,261.5,128.3,262.1,126.7,262.6,125.1,263.3,123.4,263.6,121.9,264.4,120.3,265.1,118.7,265.9,117.4,267,115.8,267.8,114.5,269,113.3,270.2,112,271.5,110.8,272.7,109.6,273.9,108.3,275.2,107.1,276.5,106.3,278,105.5,279.5,104.6,281.1,103.9,282.6,103.2,284.2,102.5,285.8,102,287.5,101.5,289.1,101.4,290.8,100.6,292.4,100.5,294.1,99.8,295.7,99.5,297.4,99.5,299.2,99.5,300.9,99.4,302.7,98.4,304.1,98.2,305.8];

// big one right, medium one upper left, small one lower left.
const _stars = [
  _Star(_bigPts, 218, 149, 0.0, 0.0),
  _Star(_midPts, 61, 71, 0.33, 0.18),
  _Star(_smallPts, 98, 260, 0.66, 0.34),
];
const _boxW = 352.0, _boxH = 311.0;

class _StarsPainter extends CustomPainter {
  _StarsPainter({
    required this.level,
    required this.pop,
    required this.loop,
    required this.accent,
    required this.size,
  }) : super(repaint: Listenable.merge([level, pop, loop]));

  final Animation<double> level, pop, loop;
  final Color accent;
  final double size;

  static const _greyOff = Color(0xFF6E6E6E);

  Path _traced(_Star st) {
    final p = Path()..moveTo(st.pts[0], st.pts[1]);
    for (var i = 2; i < st.pts.length; i += 2) {
      p.lineTo(st.pts[i], st.pts[i + 1]);
    }
    return p..close();
  }

  Path _star(double cx, double cy, double r) {
    final k = r * 0.14; // how fat the body is (smaller = thinner, more pointy)
    return Path()
      ..moveTo(cx, cy - r)
      ..quadraticBezierTo(cx + k, cy - k, cx + r, cy)
      ..quadraticBezierTo(cx + k, cy + k, cx, cy + r)
      ..quadraticBezierTo(cx - k, cy + k, cx - r, cy)
      ..quadraticBezierTo(cx - k, cy - k, cx, cy - r)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size s) {
    final scale = size / _boxW;
    canvas.translate((s.width - size) / 2, (s.height - _boxH * scale) / 2);
    canvas.scale(scale);

    final lv = Curves.easeOut.transform(level.value);
    final t = pop.value;
    final on = lv > 0.001;
    final lt = loop.value * 2 * math.pi;

    for (final st in _stars) {
      // pop in: staggered, springy, with a small spin
      final local = ((t - st.delay) / (1 - st.delay)).clamp(0.0, 1.0);
      final grow = local >= 1 ? 1.0 : Curves.elasticOut.transform(local);
      final spin = (1 - Curves.easeOut.transform(local)) * 0.9;

      // soft twinkle while on (each star at its own phase)
      final tw = on ? (0.5 + 0.5 * math.sin(lt + st.phase * 2 * math.pi)) : 0.0;
      final pulse = 1 + 0.06 * tw * lv;

      final warm = Color.lerp(accent, Colors.white, 0.45 * tw)!;
      final color = Color.lerp(_greyOff, warm, lv)!;

      canvas.save();
      canvas.translate(st.cx, st.cy);
      canvas.rotate(spin * (st.phase > 0.5 ? -1 : 1));
      canvas.scale(math.max(0.0, grow) * pulse);
      canvas.translate(-st.cx, -st.cy);

      final path = _traced(st);
      if (on) {
        canvas.drawPath(
            path,
            Paint()
              ..color = accent.withAlpha((255 * ((0.18 + 0.3 * tw) * lv)).round().clamp(0, 255))
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, 9 + 5 * tw));
      }
      canvas.drawPath(path, Paint()..color = color);
      canvas.restore();
    }

    // burst of tiny sparkles when it is switched on
    if (t < 1) {
      final p = Curves.easeOutCubic.transform(t);
      final fade = (1 - t).clamp(0.0, 1.0);
      const n = 9;
      for (var i = 0; i < n; i++) {
        final a = i / n * 2 * math.pi + 0.3;
        final dist = 40 + 120 * p + (i.isEven ? 30 : 0);
        final c = Offset(176 + math.cos(a) * dist, 155 + math.sin(a) * dist);
        final r = (i.isEven ? 9.0 : 6.0) * (1 - 0.5 * p);
        canvas.drawPath(
            _star(c.dx, c.dy, r * 1.6),
            Paint()..color = Color.lerp(accent, Colors.white, i.isEven ? 0.5 : 0)!
                .withAlpha((255 * fade).round().clamp(0, 255)));
      }
    }
  }

  @override
  bool shouldRepaint(_StarsPainter old) => old.accent != accent || old.size != size;
}
