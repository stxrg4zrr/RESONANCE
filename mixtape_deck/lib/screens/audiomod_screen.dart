import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:provider/provider.dart';

import '../player_controller.dart';
import '../playback_settings.dart';
import '../theme.dart';
import '../widgets/fade_route.dart';
import '../widgets/glow_visualizer.dart';

/// Hold the star on the Now Playing screen to get here.
Future<void> openAudiomod(BuildContext context) {
  return Navigator.of(context).push(fadePageRoute<void>((_) => const AudiomodScreen()));
}

const _mono = TextStyle(fontFamily: 'monospace', letterSpacing: -0.2);
const _quickSpeeds = [75, 90, 100, 110, 125, 150];

String _pitchText(int p) => p > 0 ? '+$p' : '$p';

String _clock(Duration d) {
  final s = d.inSeconds.clamp(0, 359999);
  final m = s ~/ 60, r = s % 60;
  return '$m:${r.toString().padLeft(2, '0')}';
}

/// A colour for a speed / pitch pair, so every preset looks different.
double _hueFor(int speed, int pitch) {
  final energy = (speed - 100) / 100 + pitch / 12;
  return ((250 + energy * 55) % 360 + 360) % 360;
}

/// 0..1 -> a colour next to the app colour (the same family the glow uses).
Color _ramp(double t, {double light = 0.62}) {
  final h = HSLColor.fromColor(kOrange);
  final hue = (((h.hue + (t - 0.5) * 110) % 360) + 360) % 360;
  return HSLColor.fromAHSL(1, hue, h.saturation.clamp(0.6, 1.0), light).toColor();
}

class AudiomodScreen extends StatefulWidget {
  const AudiomodScreen({super.key});

  @override
  State<AudiomodScreen> createState() => _AudiomodScreenState();
}

class _AudiomodScreenState extends State<AudiomodScreen> with SingleTickerProviderStateMixin {
  late final LevelsFeed _feed = LevelsFeed(this);

  @override
  void dispose() {
    _feed.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ actions

  Future<String?> _askName({
    required String title,
    required int speed,
    required int pitch,
    required String suggestion,
    required String button,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF111114),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _NameSheet(
          title: title, speed: speed, pitch: pitch, suggestion: suggestion, button: button),
    );
  }

  Future<void> _save(PlaybackSettings s) async {
    final sp = s.modSpeed, pi = s.modPitch;
    final dup = s.presets.where((p) => p.speed == sp && p.pitch == pi).toList();
    if (dup.isNotEmpty ||
        (sp == PlaybackSettings.nightcoreSpeed && pi == PlaybackSettings.nightcorePitch)) {
      final name = dup.isNotEmpty ? dup.first.name : 'Nightcore';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Already saved as "$name"')));
      return;
    }
    final name = await _askName(
        title: 'Save preset',
        speed: sp,
        pitch: pi,
        suggestion: 'My mod ${s.presets.length + 1}',
        button: 'Save');
    if (name != null) s.savePreset(name, sp, pi);
  }

  Future<void> _presetMenu(PlaybackSettings s, ModPreset p) async {
    HapticFeedback.mediumImpact();
    final act = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF111114),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('${p.name}   ${p.speed}%  ${_pitchText(p.pitch)}',
                    style: _mono.copyWith(fontSize: 12.5, color: kMuted)),
              ),
            ),
            for (final (id, icon, label) in const [
              ('rename', Icons.edit_rounded, 'Rename'),
              ('update', Icons.sync_rounded, 'Update to current speed and pitch'),
              ('delete', Icons.delete_outline_rounded, 'Delete'),
            ])
              ListTile(
                dense: true,
                leading:
                    Icon(icon, size: 20, color: id == 'delete' ? Colors.redAccent : kOrange),
                title: Text(label,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                onTap: () => Navigator.pop(sheet, id),
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
    if (act == null || !mounted) return;
    if (act == 'rename') {
      final name = await _askName(
          title: 'Rename preset',
          speed: p.speed,
          pitch: p.pitch,
          suggestion: p.name,
          button: 'Done');
      if (name != null) s.updatePreset(p.id, name: name);
    } else if (act == 'update') {
      s.updatePreset(p.id, speed: s.modSpeed, pitch: s.modPitch);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Updated "${p.name}"')));
    } else if (act == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Delete "${p.name}"?'),
          content: Text('${p.speed}% speed · pitch ${_pitchText(p.pitch)}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
          ],
        ),
      );
      if (ok == true) s.deletePreset(p.id);
    }
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final s = context.watch<PlaybackSettings>();
    final pl = context.read<PlayerController>();
    final playing = context.select<PlayerController, bool>((p) => p.playing);
    _feed.playing = playing;

    final normal = s.modSpeed == 100 && s.modPitch == 0;
    final allNormal = normal && s.bass == 0 && s.gain == 0;

    final nightcore = ModPreset('nightcore', 'Nightcore', PlaybackSettings.nightcoreSpeed,
        PlaybackSettings.nightcorePitch);
    final tiles = <ModPreset>[nightcore, ...s.presets];
    ModPreset? activePreset;
    for (final p in tiles) {
      if (s.isActive(p)) activePreset = p;
    }

    return Scaffold(
      backgroundColor: kBlack,
      body: Stack(
        children: [
          Positioned.fill(child: GlowVisualizer(feed: _feed, color: kOrange)),
          SafeArea(
            child: Column(
              children: [
                _Header(settings: s, playing: playing, normal: normal),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 18),
                    children: [
                      _Hero(
                        settings: s,
                        player: pl,
                        normal: normal,
                        presetName: activePreset?.name,
                      ),
                      const SizedBox(height: 22),

                      // ---- presets
                      const _SectionTitle('Presets', right: 'hold a saved one to edit'),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 80,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          itemCount: tiles.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 10),
                          itemBuilder: (_, i) {
                            final p = tiles[i];
                            return _PresetCard(
                              preset: p,
                              active: s.isActive(p),
                              builtIn: p.id == 'nightcore',
                              onTap: () {
                                HapticFeedback.selectionClick();
                                s.applyPreset(p);
                              },
                              onLongPress: p.id == 'nightcore' ? null : () => _presetMenu(s, p),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 24),

                      // ---- live spectrum
                      const _SectionTitle('Live spectrum', right: 'moves with the song'),
                      const SizedBox(height: 10),
                      _Glass(
                        margin: const EdgeInsets.symmetric(horizontal: 14),
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: Column(
                          children: [
                            _BandRow(feed: _feed, index: 0, tag: '01', name: 'Bass', range: '20–200 Hz'),
                            const SizedBox(height: 14),
                            _BandRow(feed: _feed, index: 1, tag: '02', name: 'Mids', range: '0.2–2 kHz'),
                            const SizedBox(height: 14),
                            _BandRow(feed: _feed, index: 2, tag: '03', name: 'Highs', range: '2–16 kHz'),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),

                      // ---- loudness graph
                      const _SectionTitle('Loudness', right: 'last 60 s'),
                      const SizedBox(height: 10),
                      _Glass(
                        margin: const EdgeInsets.symmetric(horizontal: 14),
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                        child: Column(
                          children: [
                            SizedBox(
                              height: 104,
                              width: double.infinity,
                              child: RepaintBoundary(
                                child: CustomPaint(painter: _GraphPainter(_feed)),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('60 s', style: _mono.copyWith(fontSize: 10.5, color: kMuted)),
                                Text('30 s', style: _mono.copyWith(fontSize: 10.5, color: kMuted)),
                                Text('now', style: _mono.copyWith(fontSize: 10.5, color: kMuted)),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),

                      // ---- sound boost
                      const _SectionTitle('Sound boost', right: 'works with any song'),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: [
                            Expanded(
                              child: _BoostCard(
                                icon: Icons.graphic_eq_rounded,
                                label: 'Bass boost',
                                valueText: '${s.bass}%',
                                value: s.bass.toDouble(),
                                max: 100,
                                onChanged: (v) => s.setBass(v.round()),
                                onEnd: (v) => s.setBass(v.round(), flush: true),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _BoostCard(
                                icon: Icons.volume_up_rounded,
                                label: 'Volume boost',
                                valueText: s.gain == 0 ? '0 dB' : '+${s.gain} dB',
                                value: s.gain.toDouble(),
                                max: 9,
                                onChanged: (v) => s.setGain(v.round()),
                                onEnd: (v) => s.setGain(v.round(), flush: true),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                _Footer(
                  settings: s,
                  allNormal: allNormal,
                  normal: normal,
                  onSave: () => _save(s),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ================================================================== header

class _Header extends StatelessWidget {
  const _Header({required this.settings, required this.playing, required this.normal});
  final PlaybackSettings settings;
  final bool playing, normal;

  @override
  Widget build(BuildContext context) {
    final s = settings;
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
            onPressed: () => Navigator.of(context).pop(),
          ),
          Icon(Icons.graphic_eq_rounded, size: 18, color: kOrange),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              normal ? 'Audiomod  ·  off' : 'Audiomod  ·  ${s.modSpeed}%  ·  ${_pitchText(s.modPitch)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFFC9C9CF)),
            ),
          ),
          _Pill(
            text: playing ? 'Live' : 'Paused',
            color: playing ? kOrange : kMuted,
            dot: true,
          ),
          const SizedBox(width: 16),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, this.dot = false, this.icon});
  final String text;
  final Color color;
  final bool dot;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(0x26),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: color.withAlpha(0x33)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot)
            Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          if (icon != null)
            Padding(
              padding: const EdgeInsets.only(right: 5),
              child: Icon(icon, size: 12, color: color),
            ),
          Text(text,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }
}

// ================================================================== glass panel

class _Glass extends StatelessWidget {
  const _Glass({required this.child, this.margin, this.padding});
  final Widget child;
  final EdgeInsetsGeometry? margin, padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: const Color(0xFF0B0B0E).withAlpha(0xB8),
        border: Border.all(color: Colors.white.withAlpha(0x12)),
      ),
      child: child,
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.right});
  final String text;
  final String? right;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Text(text,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w700, color: Color(0xFFE4E4E8))),
          ),
          if (right != null)
            Text(right!, style: _mono.copyWith(fontSize: 11, color: kMuted)),
        ],
      ),
    );
  }
}

// ================================================================== hero

class _Hero extends StatelessWidget {
  const _Hero({
    required this.settings,
    required this.player,
    required this.normal,
    required this.presetName,
  });

  final PlaybackSettings settings;
  final PlayerController player;
  final bool normal;
  final String? presetName;

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final track = player.current;
    final title = normal ? 'Original sound' : (presetName ?? 'Custom mod');
    final sub = track == null
        ? 'Nothing playing'
        : '${track.track.title}  ·  ${track.album.artist}';

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 4, 14, 0),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [kOrange.withAlpha(0x2E), const Color(0xFF0B0B0E).withAlpha(0xC8)],
        ),
        border: Border.all(color: Colors.white.withAlpha(0x16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ---- title row
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: Colors.white.withAlpha(0x0F),
                  border: Border.all(color: Colors.white.withAlpha(0x18)),
                ),
                child: Icon(Icons.tune_rounded, size: 24, color: kOrange),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _mono.copyWith(fontSize: 11.5, color: kMuted)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (s.bypass)
                const _Pill(text: 'Hearing original', color: Colors.white70, icon: Icons.compare_arrows_rounded)
              else if (normal)
                const _Pill(text: 'Off', color: kMuted)
              else
                _Pill(text: 'Active', color: kOrange, dot: true),
              if (s.tapeMode)
                const _Pill(text: 'Tape mode', color: Color(0xFF3DDC97), icon: Icons.album_rounded),
              if (s.bass > 0)
                _Pill(text: 'Bass ${s.bass}%', color: _ramp(0.15)),
              if (s.gain > 0)
                _Pill(text: 'Vol +${s.gain} dB', color: _ramp(0.85)),
            ],
          ),
          const SizedBox(height: 14),

          // ---- big number + stats
          _BigStats(settings: s, player: player, normal: normal),
          const SizedBox(height: 14),

          // ---- speed bar (drag it)
          _SpeedBar(settings: s),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('50%', style: _mono.copyWith(fontSize: 10.5, color: kMuted)),
              Text('100%', style: _mono.copyWith(fontSize: 10.5, color: kMuted)),
              Text('200%', style: _mono.copyWith(fontSize: 10.5, color: kMuted)),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 28,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _quickSpeeds.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, i) {
                final q = _quickSpeeds[i];
                return _QuickChip(
                  text: '$q%',
                  active: s.modSpeed == q,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    s.setMod(speed: q, flush: true);
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          _StepRow(
            label: 'Speed',
            valueText: '${s.modSpeed}%',
            onMinus: () => s.setMod(speed: s.modSpeed - 1, flush: true),
            onPlus: () => s.setMod(speed: s.modSpeed + 1, flush: true),
          ),
          const SizedBox(height: 16),

          // ---- pitch map
          Row(
            children: [
              Text('Pitch map', style: TextStyle(fontSize: 13, color: kMuted)),
              const SizedBox(width: 10),
              Expanded(child: _PitchMap(settings: s)),
              const SizedBox(width: 10),
              Text('25 steps', style: _mono.copyWith(fontSize: 11, color: kMuted)),
            ],
          ),
          const SizedBox(height: 10),
          Opacity(
            opacity: s.tapeMode ? 0.4 : 1,
            child: IgnorePointer(
              ignoring: s.tapeMode,
              child: _StepRow(
                label: s.tapeMode ? 'Pitch · follows speed' : 'Pitch',
                valueText: '${_pitchText(s.modPitch)} st',
                onMinus: () => s.setMod(pitch: s.modPitch - 1, flush: true),
                onPlus: () => s.setMod(pitch: s.modPitch + 1, flush: true),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Big speed number + pitch / time left / song length at the new speed.
class _BigStats extends StatefulWidget {
  const _BigStats({required this.settings, required this.player, required this.normal});
  final PlaybackSettings settings;
  final PlayerController player;
  final bool normal;

  @override
  State<_BigStats> createState() => _BigStatsState();
}

class _BigStatsState extends State<_BigStats> {
  // one stream for the life of the widget (a new one per rebuild would flash 0:00)
  late final Stream<Duration> _pos = widget.player.positionStream;

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final player = widget.player;
    return StreamBuilder<Duration>(
      stream: _pos,
      initialData: player.livePosition,
      builder: (context, snap) {
        final dur = player.duration;
        final pos = snap.data ?? Duration.zero;
        final f = (!widget.normal && !s.bypass) ? s.modSpeed / 100 : 1.0;
        final left = dur == null ? null : (dur - pos) * (1 / f);
        final total = dur == null ? null : dur * (1 / f);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('${s.modSpeed}',
                    style: const TextStyle(fontSize: 54, fontWeight: FontWeight.w700, height: 1.0)),
                const SizedBox(width: 2),
                Text('%',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: kMuted)),
              ],
            ),
            const Spacer(),
            _Stat(label: 'Pitch', value: '${_pitchText(s.modPitch)} st'),
            const SizedBox(width: 18),
            _Stat(label: 'Time left', value: left == null ? '–:––' : _clock(left)),
            const SizedBox(width: 18),
            _Stat(label: 'Song', value: total == null ? '–:––' : _clock(total)),
          ],
        );
      },
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label, value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: kMuted)),
        const SizedBox(height: 2),
        Text(value, style: _mono.copyWith(fontSize: 14.5, fontWeight: FontWeight.w700)),
      ],
    );
  }
}

class _QuickChip extends StatelessWidget {
  const _QuickChip({required this.text, required this.active, required this.onTap});
  final String text;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: active ? kOrange.withAlpha(0x33) : Colors.white.withAlpha(0x08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? kOrange : Colors.white.withAlpha(0x14)),
        ),
        child: Text(text,
            style: _mono.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: active ? Colors.white : const Color(0xFFB4B4BA))),
      ),
    );
  }
}

/// "Speed  [-] 128% [+]": exact steps; hold a button to keep going.
class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.label,
    required this.valueText,
    required this.onMinus,
    required this.onPlus,
  });
  final String label, valueText;
  final VoidCallback onMinus, onPlus;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: kMuted))),
        _StepBtn(icon: Icons.remove_rounded, onStep: onMinus),
        SizedBox(
          width: 70,
          child: Text(valueText,
              textAlign: TextAlign.center,
              style: _mono.copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
        ),
        _StepBtn(icon: Icons.add_rounded, onStep: onPlus),
      ],
    );
  }
}

class _StepBtn extends StatefulWidget {
  const _StepBtn({required this.icon, required this.onStep});
  final IconData icon;
  final VoidCallback onStep;

  @override
  State<_StepBtn> createState() => _StepBtnState();
}

class _StepBtnState extends State<_StepBtn> {
  Timer? _t;

  void _stop() {
    _t?.cancel();
    _t = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onStep();
      },
      onLongPressStart: (_) {
        _stop();
        _t = Timer.periodic(const Duration(milliseconds: 85), (_) => widget.onStep());
      },
      onLongPressEnd: (_) => _stop(),
      onLongPressCancel: _stop,
      child: Container(
        width: 36,
        height: 30,
        decoration: BoxDecoration(
          color: Colors.white.withAlpha(0x0C),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withAlpha(0x16)),
        ),
        child: Icon(widget.icon, size: 18, color: Colors.white70),
      ),
    );
  }
}

// ---------------------------------------------------------------- speed bar

class _SpeedBar extends StatelessWidget {
  const _SpeedBar({required this.settings});
  final PlaybackSettings settings;

  void _set(double dx, double w, {bool flush = false}) {
    final f = (dx / w).clamp(0.0, 1.0);
    var v = (50 + f * 150).round();
    if ((v - 100).abs() <= 2) v = 100; // a little magnet on 100%
    if (v != settings.modSpeed) HapticFeedback.selectionClick();
    settings.setMod(speed: v, flush: flush);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _set(d.localPosition.dx, w, flush: true),
        onHorizontalDragUpdate: (d) => _set(d.localPosition.dx, w),
        onHorizontalDragEnd: (_) => settings.setMod(speed: settings.modSpeed, flush: true),
        child: SizedBox(
          height: 30,
          width: w,
          child: CustomPaint(painter: _SpeedBarPainter((settings.modSpeed - 50) / 150)),
        ),
      );
    });
  }
}

class _SpeedBarPainter extends CustomPainter {
  _SpeedBarPainter(this.frac);
  final double frac;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, cy = size.height / 2;
    const th = 8.0;
    final track = RRect.fromLTRBR(0, cy - th / 2, w, cy + th / 2, const Radius.circular(th / 2));
    canvas.drawRRect(track, Paint()..color = Colors.white.withAlpha(0x14));

    final x = (w * frac).clamp(0.0, w);
    if (x > 1) {
      final fill = RRect.fromLTRBR(0, cy - th / 2, x, cy + th / 2, const Radius.circular(th / 2));
      canvas.drawRRect(
        fill,
        Paint()
          ..shader = LinearGradient(colors: [_ramp(0.0), _ramp(frac)])
              .createShader(Rect.fromLTWH(0, 0, math.max(x, 1), size.height)),
      );
    }
    // the 100% notch
    final nx = w * (50 / 150);
    canvas.drawRect(Rect.fromLTWH(nx - 0.75, cy - 8, 1.5, 16),
        Paint()..color = Colors.white.withAlpha(0x40));

    // glowing marker
    final m = RRect.fromLTRBR(x - 1.8, cy - 10, x + 1.8, cy + 10, const Radius.circular(2));
    canvas.drawRRect(
        m,
        Paint()
          ..color = _ramp(frac).withAlpha(0xCC)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
    canvas.drawRRect(m, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_SpeedBarPainter o) => o.frac != frac;
}

// ---------------------------------------------------------------- pitch map

class _PitchMap extends StatelessWidget {
  const _PitchMap({required this.settings});
  final PlaybackSettings settings;

  void _set(double dx, double w, {bool flush = false}) {
    if (settings.tapeMode) return;
    final i = (dx / w * 25).floor().clamp(0, 24);
    final p = i - 12;
    if (p != settings.modPitch) HapticFeedback.selectionClick();
    settings.setMod(pitch: p, flush: flush);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _set(d.localPosition.dx, w, flush: true),
        onHorizontalDragUpdate: (d) => _set(d.localPosition.dx, w),
        onHorizontalDragEnd: (_) {
          if (!settings.tapeMode) settings.setMod(pitch: settings.modPitch, flush: true);
        },
        child: Opacity(
          opacity: settings.tapeMode ? 0.5 : 1,
          child: SizedBox(
            height: 28,
            width: w,
            child: CustomPaint(painter: _PitchMapPainter(settings.modPitch)),
          ),
        ),
      );
    });
  }
}

class _PitchMapPainter extends CustomPainter {
  _PitchMapPainter(this.pitch);
  final int pitch;

  @override
  void paint(Canvas canvas, Size size) {
    const n = 25;
    final seg = size.width / n;
    final cy = size.height / 2;
    final sel = pitch + 12;
    for (var i = 0; i < n; i++) {
      final x = seg * i + seg / 2;
      final between = (i >= math.min(12, sel) && i <= math.max(12, sel));
      final h = i == sel ? 24.0 : (i == 12 ? 16.0 : (between ? 13.0 : 9.0));
      final c = _ramp(i / (n - 1));
      final r = RRect.fromLTRBR(x - 2, cy - h / 2, x + 2, cy + h / 2, const Radius.circular(2));
      if (i == sel) {
        canvas.drawRRect(
            r,
            Paint()
              ..color = c.withAlpha(0xCC)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
        canvas.drawRRect(r, Paint()..color = Colors.white);
      } else {
        final a = between ? 0.95 : (i == 12 ? 0.55 : 0.26);
        canvas.drawRRect(r, Paint()..color = (i == 12 && !between ? Colors.white : c).withValues(alpha: a));
      }
    }
  }

  @override
  bool shouldRepaint(_PitchMapPainter o) => o.pitch != pitch;
}

// ================================================================== presets

class _PresetCard extends StatelessWidget {
  const _PresetCard({
    required this.preset,
    required this.active,
    required this.builtIn,
    required this.onTap,
    this.onLongPress,
  });

  final ModPreset preset;
  final bool active, builtIn;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final hue = _hueFor(preset.speed, preset.pitch);
    final c1 = HSLColor.fromAHSL(1, hue, 0.80, 0.58).toColor();
    final c2 = HSLColor.fromAHSL(1, (hue + 38) % 360, 0.85, 0.36).toColor();
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        width: 132,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [c1.withAlpha(active ? 0x77 : 0x30), c2.withAlpha(active ? 0x44 : 0x14)],
          ),
          border: Border.all(
              color: active ? c1 : Colors.white.withAlpha(0x1A), width: active ? 1.4 : 1),
          boxShadow: active ? [BoxShadow(color: c1.withAlpha(0x55), blurRadius: 16)] : const [],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(17),
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(painter: _MiniWavePainter(preset.speed, preset.pitch)),
              ),
              Positioned(
                left: 12,
                right: 10,
                bottom: 9,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        if (builtIn) ...[
                          Icon(Icons.auto_awesome_rounded, size: 12, color: c1),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: Text(preset.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w700, height: 1.2)),
                        ),
                      ],
                    ),
                    Text('${preset.speed}%  ·  ${_pitchText(preset.pitch)}',
                        style: _mono.copyWith(
                            fontSize: 11, color: Colors.white.withAlpha(0xB0))),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniWavePainter extends CustomPainter {
  _MiniWavePainter(this.speed, this.pitch);
  final int speed, pitch;

  @override
  void paint(Canvas canvas, Size s) {
    final cycles = 1.1 + speed / 100 * 1.2;
    final lift = 0.8 + (pitch + 12) / 24 * 0.9;
    for (var i = 0; i < 3; i++) {
      final path = Path();
      final base = s.height * (0.26 + i * 0.07);
      final amp = s.height * (0.07 + i * 0.01) * lift;
      final phase = i * 0.9 + pitch * 0.35;
      for (var x = 0.0; x <= s.width; x += 3) {
        final t = x / s.width;
        final env = math.sin(t * math.pi);
        final y = base + math.sin(t * cycles * 2 * math.pi + phase) * amp * env;
        x == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 1.8 - i * 0.35
            ..color = Colors.white.withAlpha(0x90 - i * 0x28));
    }
  }

  @override
  bool shouldRepaint(_MiniWavePainter o) => o.speed != speed || o.pitch != pitch;
}

// ================================================================== live spectrum

class _BandRow extends StatelessWidget {
  const _BandRow({
    required this.feed,
    required this.index,
    required this.tag,
    required this.name,
    required this.range,
  });
  final LevelsFeed feed;
  final int index;
  final String tag, name, range;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(tag, style: _mono.copyWith(fontSize: 12, color: kMuted)),
        const SizedBox(width: 10),
        SizedBox(
          width: 44,
          child: Text(name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
        Expanded(
          child: SizedBox(
            height: 18,
            child: RepaintBoundary(
              child: CustomPaint(painter: _BarPainter(feed, index)),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 66,
          child: Text(range,
              textAlign: TextAlign.right, style: _mono.copyWith(fontSize: 11, color: kMuted)),
        ),
        SizedBox(
          width: 40,
          child: AnimatedBuilder(
            animation: feed,
            builder: (_, __) => Text('${feed.pct[index]}%',
                textAlign: TextAlign.right,
                style: _mono.copyWith(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ),
      ],
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter(this.feed, this.index) : super(repaint: feed);
  final LevelsFeed feed;
  final int index;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, cy = size.height / 2;
    const th = 7.0;
    canvas.drawRRect(
      RRect.fromLTRBR(0, cy - th / 2, w, cy + th / 2, const Radius.circular(th / 2)),
      Paint()..color = Colors.white.withAlpha(0x12),
    );
    final lvl = feed.v[index].clamp(0.0, 1.0);
    final x = math.max(3.0, w * lvl);
    final t = index / 2;
    canvas.drawRRect(
      RRect.fromLTRBR(0, cy - th / 2, x, cy + th / 2, const Radius.circular(th / 2)),
      Paint()
        ..shader = LinearGradient(colors: [_ramp(t, light: 0.5), _ramp(t)])
            .createShader(Rect.fromLTWH(0, 0, math.max(x, 1), size.height)),
    );
    final m = RRect.fromLTRBR(x - 1.5, cy - 8, x + 1.5, cy + 8, const Radius.circular(2));
    canvas.drawRRect(
        m,
        Paint()
          ..color = _ramp(t).withAlpha(0xCC)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
    canvas.drawRRect(m, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _BarPainter o) => o.feed != feed || o.index != index;
}

// ================================================================== loudness graph

class _GraphPainter extends CustomPainter {
  _GraphPainter(this.feed) : super(repaint: feed);
  final LevelsFeed feed;

  @override
  void paint(Canvas canvas, Size size) {
    final left = 0.0, top = 6.0;
    final right = size.width - 8, bottom = size.height - 4;
    final pw = right - left, ph = bottom - top;

    final grid = Paint()
      ..color = Colors.white.withAlpha(0x0F)
      ..strokeWidth = 1;
    for (var i = 0; i < 3; i++) {
      final y = top + ph * i / 2;
      canvas.drawLine(Offset(left, y), Offset(size.width, y), grid);
    }

    final hst = feed.history;
    if (hst.length < 2) return;

    final pts = <Offset>[];
    for (var i = 0; i < hst.length; i++) {
      final x = right - (hst.length - 1 - i) / 239 * pw;
      final y = bottom - hst[i].clamp(0.0, 1.0) * ph * 0.95;
      pts.add(Offset(x, y));
    }

    final line = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i - 1], b = pts[i];
      final mid = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
      line.quadraticBezierTo(a.dx, a.dy, mid.dx, mid.dy);
    }
    line.lineTo(pts.last.dx, pts.last.dy);

    final fill = Path.from(line)
      ..lineTo(pts.last.dx, bottom)
      ..lineTo(pts.first.dx, bottom)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_ramp(0.7).withAlpha(0x66), _ramp(0.3).withAlpha(0x00)],
        ).createShader(Rect.fromLTWH(0, top, size.width, ph)),
    );
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..shader = LinearGradient(colors: [_ramp(0.15), _ramp(0.9)])
            .createShader(Rect.fromLTWH(left, 0, pw, size.height)),
    );

    final end = pts.last;
    canvas.drawCircle(
        end,
        9,
        Paint()
          ..color = _ramp(0.9).withAlpha(0x88)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7));
    canvas.drawCircle(end, 5, Paint()..color = _ramp(0.9));
    canvas.drawCircle(
        end,
        5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _GraphPainter o) => o.feed != feed;
}

// ================================================================== boost cards

class _BoostCard extends StatelessWidget {
  const _BoostCard({
    required this.icon,
    required this.label,
    required this.valueText,
    required this.value,
    required this.max,
    required this.onChanged,
    required this.onEnd,
  });

  final IconData icon;
  final String label, valueText;
  final double value, max;
  final ValueChanged<double> onChanged, onEnd;

  @override
  Widget build(BuildContext context) {
    final on = value > 0;
    return _Glass(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: on ? kOrange : kMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: kMuted)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(valueText,
              style: _mono.copyWith(
                  fontSize: 21, fontWeight: FontWeight.w700, color: on ? kOrange : Colors.white)),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              activeTrackColor: kOrange,
              inactiveTrackColor: Colors.white12,
              thumbColor: Colors.white,
              overlayColor: kOrange.withAlpha(0x2A),
              thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 6.5, elevation: 0, pressedElevation: 0),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              trackShape: const RoundedRectSliderTrackShape(),
              tickMarkShape: SliderTickMarkShape.noTickMark,
            ),
            child: Slider(
              value: value.clamp(0, max).toDouble(),
              min: 0,
              max: max,
              divisions: max.round(),
              onChanged: (v) {
                if (v.round() != value.round()) HapticFeedback.selectionClick();
                onChanged(v);
              },
              onChangeEnd: onEnd,
            ),
          ),
        ],
      ),
    );
  }
}

// ================================================================== footer

class _Footer extends StatelessWidget {
  const _Footer({
    required this.settings,
    required this.allNormal,
    required this.normal,
    required this.onSave,
  });
  final PlaybackSettings settings;
  final bool allNormal, normal;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final s = settings;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF08080A).withAlpha(0xD0),
        border: Border(top: BorderSide(color: Colors.white.withAlpha(0x12))),
      ),
      child: LayoutBuilder(builder: (context, c) {
        return FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: math.max(c.maxWidth, 350),
            child: Row(
              children: [
                _PillSwitch(
                  value: s.tapeMode,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    s.setTapeMode(v);
                  },
                ),
                const SizedBox(width: 8),
                const Text('Tape', style: TextStyle(fontSize: 13.5, color: Color(0xFFC9C9CF))),
                const Spacer(),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: allNormal ? null : s.resetAll,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    child: Text('Reset',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: allNormal ? Colors.white24 : const Color(0xFFFF6B6B))),
                  ),
                ),
                const SizedBox(width: 4),
                _HoldOriginal(settings: s, enabled: !normal),
                const SizedBox(width: 8),
                _SaveButton(enabled: !normal, onTap: onSave),
              ],
            ),
          ),
        );
      }),
    );
  }
}

class _PillSwitch extends StatelessWidget {
  const _PillSwitch({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 44,
        height: 25,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: value ? kOrange : const Color(0xFF3A3A3F),
          borderRadius: BorderRadius.circular(13),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 19,
            height: 19,
            decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
          ),
        ),
      ),
    );
  }
}

/// Press and hold: the mod is off so you hear the real song. Let go and the
/// mod is back, exactly as it was.
class _HoldOriginal extends StatefulWidget {
  const _HoldOriginal({required this.settings, required this.enabled});
  final PlaybackSettings settings;
  final bool enabled;

  @override
  State<_HoldOriginal> createState() => _HoldOriginalState();
}

class _HoldOriginalState extends State<_HoldOriginal> {
  late final PlaybackSettings _s = widget.settings;

  void _down() {
    if (!widget.enabled) return;
    HapticFeedback.selectionClick();
    _s.setBypass(true);
  }

  void _up() => _s.setBypass(false);

  @override
  void dispose() {
    // never leave the mod switched off by accident (the tree is locked right now)
    final s = _s;
    Future.microtask(() => s.setBypass(false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final held = _s.bypass;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: widget.enabled ? 1 : 0.35,
      child: Listener(
        onPointerDown: (_) => _down(),
        onPointerUp: (_) => _up(),
        onPointerCancel: (_) => _up(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: held ? Colors.white.withAlpha(0x2A) : Colors.white.withAlpha(0x0A),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: held ? Colors.white70 : Colors.white.withAlpha(0x2A)),
          ),
          child: Text(held ? 'Original' : 'Hold: original',
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: held ? Colors.white : const Color(0xFFD0D0D6))),
        ),
      ),
    );
  }
}

class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.enabled, required this.onTap});
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: enabled ? 1 : 0.35,
      child: Material(
        color: kOrange,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: enabled ? onTap : null,
          child: const SizedBox(
            height: 40,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                child: Text('Save',
                    style: TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ================================================================== name sheet

class _NameSheet extends StatefulWidget {
  const _NameSheet({
    required this.title,
    required this.speed,
    required this.pitch,
    required this.suggestion,
    required this.button,
  });
  final String title, suggestion, button;
  final int speed, pitch;

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final TextEditingController _c = TextEditingController(text: widget.suggestion);

  @override
  void initState() {
    super.initState();
    _c.selection = TextSelection(baseOffset: 0, extentOffset: _c.text.length);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _c.text.trim());

  @override
  Widget build(BuildContext context) {
    final hue = _hueFor(widget.speed, widget.pitch);
    final dot = HSLColor.fromAHSL(1, hue, 0.78, 0.55).toColor();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 34,
                  height: 4,
                  decoration: BoxDecoration(
                      color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 16),
              Text(widget.title,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 5),
              Row(
                children: [
                  Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
                  const SizedBox(width: 7),
                  Text('${widget.speed}%  ·  ${_pitchText(widget.pitch)} st',
                      style: _mono.copyWith(fontSize: 12.5, color: kMuted)),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _c,
                autofocus: true,
                maxLength: 24,
                style: const TextStyle(fontSize: 15),
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _done(),
                decoration: InputDecoration(
                  hintText: 'Preset name',
                  counterText: '',
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white.withAlpha(0x10),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: kOrange, width: 1.4)),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: kOrange,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: _done,
                  child: Text(widget.button,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
