import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/geo/geo_math.dart';
import '../shell/home_shell.dart';
import '../tours/tour.dart';
import '../tours/tour_widgets.dart';
import '../tours/tours_state.dart';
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
    final savedIds = {for (final s in saved) s.placeId};
    final tours = [
      for (final t in ref.watch(toursProvider).value ?? const <Tour>[])
        if (savedIds.contains(t.savedId)) t,
    ];
    if (pos != null) {
      places.sort(
        (a, b) => GeoMath.distanceM(
          pos.latitude,
          pos.longitude,
          a.lat,
          a.lon,
        ).compareTo(GeoMath.distanceM(pos.latitude, pos.longitude, b.lat, b.lon)),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Merkliste')),
      body: places.isEmpty && tours.isEmpty
          ? const EmptyHint(
              icon: Icons.bookmark_border,
              text: 'Noch nichts gemerkt.\nTippe auf der Karte ein Ziel oder unter „Touren“ eine Wanderung an und wähle „Merken“.',
            )
          : ListView.builder(
              itemCount:
                  places.length + (tours.isEmpty ? 0 : tours.length + 1) + (places.isEmpty || tours.isEmpty ? 0 : 1),
              itemBuilder: (context, i) {
                Widget header(String text) => Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(text, style: Theme.of(context).textTheme.titleSmall),
                );
                if (tours.isNotEmpty) {
                  if (i == 0) return header('Touren');
                  if (i <= tours.length) {
                    final t = tours[i - 1];
                    return ListTile(
                      leading: TourNumber(t.number, size: 36),
                      title: Text(t.title),
                      subtitle: TourFacts(t),
                      trailing: TourSaveButton(t, compact: true),
                      onTap: () => showTourOnMap(ref, t),
                    );
                  }
                  if (places.isNotEmpty && i == tours.length + 1) return header('Ziele');
                  i -= tours.length + (places.isEmpty ? 1 : 2);
                }
                final p = places[i];
                final d = pos == null ? null : GeoMath.distanceM(pos.latitude, pos.longitude, p.lat, p.lon);
                return ListTile(
                  leading: CategoryIcon(region!.categoryById[p.cat], size: 36),
                  title: Text(p.name),
                  subtitle: Text(
                    [p.where, if (d != null) GeoMath.formatDistance(d)].where((s) => s.isNotEmpty).join(' · '),
                  ),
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
