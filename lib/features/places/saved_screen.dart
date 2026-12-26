import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/geo/geo_math.dart';
import '../shell/home_shell.dart';
import '../tracking/tracks_screen.dart' show EmptyHint;
import 'category_icon.dart';
import 'place_sheet.dart' show planRoute;

class SavedScreen extends ConsumerWidget {
  const SavedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final region = ref.watch(regionProvider).value;
    final saved = ref.watch(savedPlacesProvider).value ?? const [];
    final pos = ref.watch(locationProvider);
    final places = [for (final s in saved) ?region?.placeById[s.placeId]];
    if (pos != null) {
      places.sort((a, b) => GeoMath.distanceM(pos.latitude, pos.longitude, a.lat, a.lon)
          .compareTo(GeoMath.distanceM(pos.latitude, pos.longitude, b.lat, b.lon)));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Merkliste')),
      body: places.isEmpty
          ? const EmptyHint(
              icon: Icons.bookmark_border,
              text: 'Noch nichts gemerkt.\nTippe auf der Karte ein Ziel an und wähle „Merken“.',
            )
          : ListView.builder(
              itemCount: places.length,
              itemBuilder: (context, i) {
                final p = places[i];
                final d = pos == null ? null : GeoMath.distanceM(pos.latitude, pos.longitude, p.lat, p.lon);
                return ListTile(
                  leading: CategoryIcon(region!.categoryById[p.cat], size: 36),
                  title: Text(p.name),
                  subtitle: Text([p.where, if (d != null) GeoMath.formatDistance(d)].where((s) => s.isNotEmpty).join(' · ')),
                  trailing: IconButton(
                    tooltip: 'Route planen',
                    icon: const Icon(Icons.directions),
                    onPressed: () => planRoute(context, ref, p),
                  ),
                  onTap: () {
                    ref.read(homeTabProvider.notifier).go(0);
                    ref.read(selectedPlaceIdProvider.notifier).select(p.id);
                  },
                );
              },
            ),
    );
  }
}
