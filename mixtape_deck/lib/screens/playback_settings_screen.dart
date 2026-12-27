import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../playback_settings.dart';
import '../theme.dart';

/// Settings -> Playback settings.
///
/// No gapless switch: gapless (0 ms) playback is always on in the native player.
class PlaybackSettingsScreen extends StatelessWidget {
  const PlaybackSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<PlaybackSettings>();
    return Scaffold(
      appBar: AppBar(title: const Text('Playback settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!Platform.isIOS && !Platform.isWindows) Card(
            color: kCard,
            child: SwitchListTile(
              secondary: Icon(Icons.headphones_rounded, color: kOrange),
              title: const Text('Play together with other apps',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text(
                  'Keep playing when another app makes sound, instead of pausing.'),
              value: s.mix,
              onChanged: s.setMix,
            ),
          ),
          Card(
            color: kCard,
            child: Column(
              children: [
                SwitchListTile(
                  secondary: Icon(Icons.graphic_eq_rounded, color: kOrange),
                  title: const Text('Crossfade',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Set the fade and overlap between tracks'),
                  value: s.crossfade,
                  onChanged: s.setCrossfade,
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: s.crossfade
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(72, 0, 16, 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Slider(
                                  min: 1,
                                  max: 12,
                                  divisions: 11,
                                  value: s.crossfadeSec.toDouble(),
                                  onChanged: (v) => s.setCrossfadeSec(v.round()),
                                ),
                              ),
                              SizedBox(
                                width: 34,
                                child: Text('${s.crossfadeSec} s',
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(color: kMuted)),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              ],
            ),
          ),
          if (!Platform.isIOS && !Platform.isWindows) Card(
            color: kCard,
            child: SwitchListTile(
              secondary: Icon(Icons.speaker_rounded, color: kOrange),
              title: const Text('Mono audio',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Left and right speakers play the same audio.'),
              value: s.mono,
              onChanged: s.setMono,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Text(
              s.crossfade
                  ? 'Gapless is always on. While crossfade is on, songs overlap instead.'
                  : 'Gapless (0 ms) playback is always on, nothing to switch.',
              style: const TextStyle(color: kMuted, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}
