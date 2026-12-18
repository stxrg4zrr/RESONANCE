import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../playback_settings.dart';
import '../theme.dart';

String fmtLeft(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final sec = d.inSeconds.remainder(60);
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// Bottom sheet: Turn off / 10 / 20 / 30 / 60 minutes / Custom + "Play last one to end".
Future<void> showSleepTimerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1B1B1B),
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (sheet) => const _SleepSheet(),
  );
}

class _SleepSheet extends StatefulWidget {
  const _SleepSheet();

  @override
  State<_SleepSheet> createState() => _SleepSheetState();
}

class _SleepSheetState extends State<_SleepSheet> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _custom(PlaybackSettings s) async {
    final c = TextEditingController();
    final minutes = await showDialog<int>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Custom sleep timer'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
              suffixText: 'minutes', hintText: 'e.g. 45'),
          onSubmitted: (v) => Navigator.pop(d, int.tryParse(v.trim())),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(d, int.tryParse(c.text.trim())),
              child: const Text('Set')),
        ],
      ),
    );
    if (minutes != null && minutes > 0) {
      s.setSleepMinutes(minutes.clamp(1, 1440));
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<PlaybackSettings>();
    final left = s.sleepLeft;
    final off = left == null;
    final blue = Theme.of(context).colorScheme.primary;

    Widget option(String label, {required bool selected, required VoidCallback onTap, Widget? trailing}) {
      return InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
          child: Row(
            children: [
              Expanded(
                child: Text(label,
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: selected ? kOrange : Colors.white70)),
              ),
              if (trailing != null) trailing,
              if (selected) Icon(Icons.check_rounded, color: kOrange, size: 28),
            ],
          ),
        ),
      );
    }

    void pick(int min) {
      s.setSleepMinutes(min);
      Navigator.pop(context);
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 6),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Sleep timer',
                        style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                  ),
                  if (!off)
                    Text(fmtLeft(left!),
                        style: TextStyle(
                            color: kOrange, fontWeight: FontWeight.w700, fontSize: 16)),
                ],
              ),
            ),
            option('Turn off', selected: off, onTap: () => pick(0)),
            for (final m in const [10, 20, 30, 60])
              option('$m minutes later',
                  selected: !off && s.sleepPickedMin == m, onTap: () => pick(m)),
            option('Custom',
                selected: !off && ![10, 20, 30, 60].contains(s.sleepPickedMin) && s.sleepPickedMin > 0,
                onTap: () => _custom(s),
                trailing: const Padding(
                  padding: EdgeInsets.only(right: 4),
                  child: Row(children: [
                    Text('Set', style: TextStyle(color: kMuted, fontWeight: FontWeight.w600)),
                    Icon(Icons.chevron_right_rounded, color: kMuted),
                  ]),
                )),
            const Divider(height: 1, indent: 24, endIndent: 24, color: Colors.white12),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
              title: const Text('Play last one to end',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              subtitle: const Text('When the time is up, finish the current song first.'),
              value: s.sleepLast,
              activeColor: blue,
              onChanged: s.setSleepLast,
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

/// The "Sleep timer  Off >" row for Settings (shows the countdown while running).
class SleepTimerTile extends StatefulWidget {
  const SleepTimerTile({super.key});

  @override
  State<SleepTimerTile> createState() => _SleepTimerTileState();
}

class _SleepTimerTileState extends State<SleepTimerTile> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final s = context.read<PlaybackSettings>();
      if (s.sleepEnd != null) {
        if (s.sleepLeft == null) {
          s.load(); // it ran out: ask the player what happened
        } else if (mounted) {
          setState(() {});
        }
      }
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<PlaybackSettings>();
    final left = s.sleepLeft;
    return Card(
      color: kCard,
      child: ListTile(
        // the tribal crescent moon (assets/moon_tribal.png), tinted like the old icon
        leading: SizedBox(
          width: 28,
          height: 28,
          child: Image.asset('assets/moon_tribal.png',
              color: kOrange,
              colorBlendMode: BlendMode.srcIn,
              filterQuality: FilterQuality.high),
        ),
        title: const Text('Sleep timer', style: TextStyle(fontWeight: FontWeight.w700)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(left == null ? 'Off' : fmtLeft(left),
                style: TextStyle(
                    color: left == null ? kMuted : kOrange,
                    fontWeight: FontWeight.w700)),
            const Icon(Icons.chevron_right, color: kMuted),
          ],
        ),
        onTap: () => showSleepTimerSheet(context),
      ),
    );
  }
}
