import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';

void showLayersSheet(BuildContext context) => showModalBottomSheet(context: context, builder: (_) => const LayersSheet());

class LayersSheet extends ConsumerWidget {
  const LayersSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(mapSettingsProvider);
    final n = ref.read(mapSettingsProvider.notifier);
    final l = s.layers;
    Widget tile(String title, IconData icon, bool v, ValueChanged<bool> on) =>
        SwitchListTile(secondary: Icon(icon), title: Text(title), value: v, onChanged: on);
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text('Kartenebenen', style: Theme.of(context).textTheme.titleLarge),
          ),
          tile('Meine Fotos', Icons.photo_outlined, s.photos, (v) => n.set(s.copyWith(photos: v))),
          tile('Meine Wanderungen', Icons.timeline, s.tracks, (v) => n.set(s.copyWith(tracks: v))),
          const Divider(),
          tile('Wanderwege', Icons.signpost_outlined, l.trails, (v) => n.set(s.copyWith(layers: l.copyWith(trails: v)))),
          tile('Straßen', Icons.add_road, l.roads, (v) => n.set(s.copyWith(layers: l.copyWith(roads: v)))),
          tile('Bahnstrecken', Icons.train_outlined, l.rail, (v) => n.set(s.copyWith(layers: l.copyWith(rail: v)))),
          tile('Naturparks', Icons.park_outlined, l.parks, (v) => n.set(s.copyWith(layers: l.copyWith(parks: v)))),
          tile('Kreisgrenzen', Icons.border_style, l.kreise, (v) => n.set(s.copyWith(layers: l.copyWith(kreise: v)))),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Text('Kartendaten © OpenStreetMap-Mitwirkende (ODbL). Die Karte funktioniert offline.',
                style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
