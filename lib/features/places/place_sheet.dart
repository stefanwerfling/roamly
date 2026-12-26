import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/geo/geo_math.dart';
import '../../data/models/photo.dart';
import '../../data/regions/region_models.dart';
import '../../services/app_paths.dart';
import '../photos/photo_viewer.dart';
import '../route/route_launcher.dart';
import '../tracking/tracking_panel.dart';
import 'category_icon.dart';

/// Destination being navigated to with Google Maps; on return the app offers to start the hike there.
class PendingRouteNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? placeId) => state = placeId;
}

final pendingRouteProvider = NotifierProvider<PendingRouteNotifier, String?>(PendingRouteNotifier.new);

/// Photos taken at / near a place (linked, or within 400 m).
List<Photo> photosAt(Place p, List<Photo> photos) => photos
    .where((ph) =>
        ph.placeId == p.id ||
        (ph.lat != null && GeoMath.distanceM(ph.lat!, ph.lon!, p.lat, p.lon) < 400))
    .toList();

Future<void> planRoute(BuildContext context, WidgetRef ref, Place place) async {
  final mode = await showModalBottomSheet<TravelMode>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Route zu ${place.name}', style: Theme.of(context).textTheme.titleMedium),
          ),
          for (final m in TravelMode.values)
            ListTile(leading: Icon(m.icon), title: Text(m.label), onTap: () => Navigator.pop(context, m)),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Text('Die Navigation öffnet Google Maps (App oder Browser).', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    ),
  );
  if (mode == null) return;
  ref.read(pendingRouteProvider.notifier).set(place.id);
  final ok = await RouteLauncher.open(place.latLng, mode: mode);
  if (!ok && context.mounted) {
    ref.read(pendingRouteProvider.notifier).set(null);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Google Maps konnte nicht geöffnet werden.')));
  }
}

class PlaceCard extends ConsumerWidget {
  const PlaceCard({super.key, required this.place, required this.region});

  final Place place;
  final RegionData region;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final cat = region.categoryById[place.cat];
    final saved = ref.watch(savedIdsProvider).contains(place.id);
    final tracking = ref.watch(trackingProvider.select((s) => s.active));
    final pos = ref.watch(locationProvider);
    final photos = photosAt(place, ref.watch(photosProvider).value ?? const []);
    final dist = pos == null ? null : GeoMath.distanceM(pos.latitude, pos.longitude, place.lat, place.lon);
    final facts = <String>[
      if (place.star >= 1) '★' * place.star,
      'ca. ${GeoMath.formatHours(place.hours)}',
      if (place.km != null) '${place.km!.round()} km Weg',
      if (place.ele != null) '${place.ele} m ü. NN',
      if (dist != null) '${GeoMath.formatDistance(dist)} entfernt',
    ];

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: Material(
          elevation: 6,
          shadowColor: Colors.black38,
          color: cs.surface,
          borderRadius: BorderRadius.circular(22),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              // wide screens: from below the search bar down to the navigation bar
              maxHeight: MediaQuery.sizeOf(context).width > 720
                  ? MediaQuery.sizeOf(context).height - 180
                  : MediaQuery.sizeOf(context).height * 0.5,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CategoryIcon(cat, size: 40),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(place.name, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                            Text(
                              [place.kind ?? cat?.name, place.where].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
                              style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Schließen',
                        icon: const Icon(Icons.close),
                        onPressed: () => ref.read(selectedPlaceIdProvider.notifier).select(null),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(facts.join('  ·  '), style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => planRoute(context, ref, place),
                        icon: const Icon(Icons.directions),
                        label: const Text('Route planen'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => ref.read(savedPlaceRepositoryProvider).toggle(region.info.id, place.id),
                        icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
                        label: Text(saved ? 'Gemerkt' : 'Merken'),
                      ),
                      if (!tracking)
                        OutlinedButton.icon(
                          onPressed: () => startHike(context, ref, place: place),
                          icon: const Icon(Icons.hiking),
                          label: const Text('Wanderung hier'),
                        ),
                      if (place.wikiUri != null)
                        TextButton.icon(
                          onPressed: () => RouteLauncher.openWeb(place.wikiUri!),
                          icon: const Icon(Icons.menu_book_outlined, size: 18),
                          label: const Text('Wikipedia'),
                        ),
                      if (place.web != null)
                        TextButton.icon(
                          onPressed: () => RouteLauncher.openWeb(Uri.parse(place.web!)),
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: const Text('Website'),
                        ),
                    ],
                  ),
                  if (place.text != null) ...[
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(place.text!, style: theme.textTheme.bodyMedium?.copyWith(height: 1.4)),
                    ),
                  ],
                  if (place.from != null && place.from!.isNotEmpty && place.to != null && place.to!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text('${place.from} → ${place.to}', style: theme.textTheme.bodySmall),
                  ],
                  if (place.tags.isNotEmpty || place.unesco) ...[
                    const SizedBox(height: 10),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final t in place.tags) Chip(label: Text(t), visualDensity: VisualDensity.compact),
                    ]),
                  ],
                  if (photos.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 72,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: photos.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 6),
                        itemBuilder: (context, i) => GestureDetector(
                          onTap: () => context.push('/photos', extra: PhotoViewerArgs(photos, i)),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.file(File(AppPaths.instance.abs(photos[i].thumbPath)),
                                width: 72, height: 72, fit: BoxFit.cover, cacheWidth: 160),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
