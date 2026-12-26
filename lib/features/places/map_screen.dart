import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../data/models/photo.dart';
import '../../data/models/track.dart';
import '../../data/regions/region_models.dart';
import '../../map/layers/marker_layer.dart';
import '../../map/layers/track_layer.dart';
import '../../map/roamly_map.dart';
import '../../services/app_paths.dart';
import '../../services/location_service.dart';
import '../photos/photo_viewer.dart';
import '../settings/layers_sheet.dart';
import '../tours/tour.dart';
import '../tours/tour_overlay.dart';
import '../tours/tour_widgets.dart';
import '../tours/tours_state.dart';
import '../tracking/tracking_panel.dart';
import 'category_icon.dart';
import 'filter_sheet.dart';
import 'place_sheet.dart';

/// Finished tracks as map lines (loaded when the track list changes).
final trackLinesProvider = FutureProvider<List<TrackLine>>((ref) async {
  final region = await ref.watch(regionProvider.future);
  final tracks = ref.watch(tracksProvider).value ?? const <Track>[];
  final repo = ref.watch(trackRepositoryProvider);
  final out = <TrackLine>[];
  for (final t in tracks.where((t) => t.status == TrackStatus.finished)) {
    out.add(TrackLine(id: t.id, segments: segmentsOf(await repo.points(t.id), region), partner: !t.isMine));
  }
  return out;
});

List<List<Offset>> segmentsOf(List<TrackPoint> points, RegionData region) {
  final segs = <List<Offset>>[];
  int? seg;
  for (final p in points) {
    if (p.segment != seg) {
      segs.add([]);
      seg = p.segment;
    }
    segs.last.add(region.projection.project(p.lat, p.lon));
  }
  return segs;
}

List<MapPhoto> mapPhotosOf(List<Photo> photos, RegionData region) => [
  for (final p in photos)
    if (p.lat != null && p.lon != null)
      MapPhoto(
        id: p.id,
        world: region.projection.project(p.lat!, p.lon!),
        thumbPath: AppPaths.instance.abs(p.thumbPath),
      ),
];

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  bool _fitted = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => ref.read(locationProvider.notifier).setBackground(true),
      onShow: () => ref.read(locationProvider.notifier).setBackground(false),
      onResume: _backFromNavigation,
    );
    _focus.addListener(() => setState(() {}));
    Future.microtask(() => ref.read(locationProvider.notifier).resumeIfAllowed());
  }

  /// Back from Google Maps: offer to start the hike at the destination.
  Future<void> _backFromNavigation() async {
    final id = ref.read(pendingRouteProvider);
    if (id == null || ref.read(trackingProvider).active) return;
    ref.read(pendingRouteProvider.notifier).set(null);
    final place = ref.read(regionProvider).value?.placeById[id];
    if (place == null || !mounted) return;
    final start = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Bei ${place.name} angekommen?'),
        content: const Text(
          'Starte die Aufzeichnung, sobald du losläufst. Fotos kannst du unterwegs direkt hinzufügen.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Später')),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.hiking),
            label: const Text('Wanderung starten'),
          ),
        ],
      ),
    );
    if (start == true && mounted) await startHike(context, ref, place: place);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  static bool _wide(BuildContext context) => MediaQuery.sizeOf(context).width > 720;

  /// Room for the search bar on top and the start button below.
  static const _overviewPadding = EdgeInsets.fromLTRB(16, 72, 64, 28);

  void _clearSearch() {
    _search.clear();
    ref.read(placeFilterProvider.notifier).setQuery('');
    _focus.unfocus();
  }

  void _flyTo(Place p) {
    final c = ref.read(mapControllerProvider);
    final s = math.max(c.scale, math.max(2.5, tierIcon[p.tier] * 1.4));
    // keep the place clear of the info card (below in portrait, left on wide screens)
    final shift = _wide(context) ? Offset(-c.size.width * 0.2 / s, 0) : Offset(0, c.size.height * 0.18 / s);
    c.animateTo(center: p.world + shift, scale: math.min(s, 40));
  }

  Future<void> _locate() async {
    final access = await ref.read(locationProvider.notifier).follow();
    if (!mounted) return;
    if (access != LocationAccess.granted) {
      showLocationDenied(context, access, ref);
      return;
    }
    final pos = ref.read(locationProvider);
    final region = ref.read(regionProvider).value;
    if (pos == null || region == null) return;
    final c = ref.read(mapControllerProvider);
    c.animateTo(center: region.projection.project(pos.latitude, pos.longitude), scale: math.max(c.scale, 8));
  }

  @override
  Widget build(BuildContext context) {
    final regionAsync = ref.watch(regionProvider);
    ref.listen(selectedPlaceIdProvider, (_, id) {
      final p = id == null ? null : ref.read(regionProvider).value?.placeById[id];
      if (p != null) _flyTo(p);
    });
    ref.listen(selectedTourProvider, (_, n) {
      final region = ref.read(regionProvider).value;
      final tour = _tourOf(n);
      final b = tour == null || region == null ? null : tourBounds(tour, region);
      // room for the search bar above and the tour card below
      if (b != null) {
        ref
            .read(mapControllerProvider)
            .fit(b, padding: EdgeInsets.fromLTRB(40, 110, 40, MediaQuery.sizeOf(context).height * 0.42), maxScale: 40);
      }
    });
    return regionAsync.when(
      loading: () => const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Karte wird geladen …')],
        ),
      ),
      error: (e, _) => Center(
        child: Padding(padding: const EdgeInsets.all(24), child: Text('Karte konnte nicht geladen werden:\n$e')),
      ),
      data: _buildMap,
    );
  }

  Tour? _tourOf(int? n) {
    if (n == null) return null;
    for (final t in ref.read(toursProvider).value ?? const <Tour>[]) {
      if (t.number == n) return t;
    }
    return null;
  }

  Widget _buildMap(RegionData region) {
    final controller = ref.watch(mapControllerProvider);
    if (!_fitted) {
      _fitted = true;
      controller.fit(region.geometry.outline.bounds, padding: _overviewPadding, animate: false);
    }
    final places = ref.watch(filteredPlacesProvider);
    final selectedId = ref.watch(selectedPlaceIdProvider);
    final selected = selectedId == null ? null : region.placeById[selectedId];
    ref.watch(toursProvider);
    final tour = _tourOf(ref.watch(selectedTourProvider));
    final saved = ref.watch(savedIdsProvider);
    final settings = ref.watch(mapSettingsProvider);
    final tracking = ref.watch(trackingProvider);
    final pos = ref.watch(locationProvider);
    final photos = settings.photos ? ref.watch(photosProvider).value ?? const <Photo>[] : const <Photo>[];
    final lines = <TrackLine>[
      if (settings.tracks) ...?ref.watch(trackLinesProvider).value,
      if (tracking.active) TrackLine(id: 'live', segments: segmentsOf(tracking.points, region), live: true),
    ];
    final filter = ref.watch(placeFilterProvider);
    final results = _focus.hasFocus ? ref.watch(searchResultsProvider) : const <Place>[];
    final villageHits = _focus.hasFocus ? ref.watch(villageResultsProvider) : const <Village>[];

    return Stack(
      children: [
        RoamlyMap(
          region: region,
          controller: controller,
          places: places,
          loadPlan: (id) => ref.read(regionRepositoryProvider).plan(region.info, id),
          loadTile: (key) => ref.read(regionRepositoryProvider).tile(region.info, key),
          layers: settings.layers,
          selectedPlaceId: selectedId,
          selectedTrailId: selected?.trail,
          saved: saved,
          tracks: lines,
          photos: mapPhotosOf(photos, region),
          location: pos == null ? null : region.projection.project(pos.latitude, pos.longitude),
          locationAccuracyM: pos?.accuracy ?? 0,
          heading: pos?.heading,
          onPlaceTap: (p) {
            _focus.unfocus();
            ref.read(selectedPlaceIdProvider.notifier).select(p.id);
          },
          onEmptyTap: () {
            _focus.unfocus();
            ref.read(selectedPlaceIdProvider.notifier).select(null);
          },
          onPhotosTap: (list) {
            final all = photos.where((p) => list.any((m) => m.id == p.id)).toList();
            context.push('/photos', extra: PhotoViewerArgs(all, 0));
          },
        ),
        if (tour != null) TourOverlay(tour: tour, region: region, controller: controller),
        // map buttons
        Positioned(
          right: 12 + MediaQuery.paddingOf(context).right,
          top: MediaQuery.paddingOf(context).top + 74,
          child: Column(
            children: [
              _RoundButton(icon: Icons.layers_outlined, tooltip: 'Ebenen', onTap: () => showLayersSheet(context)),
              const SizedBox(height: 10),
              _RoundButton(icon: Icons.my_location, tooltip: 'Mein Standort', onTap: _locate),
              const SizedBox(height: 10),
              _RoundButton(
                icon: Icons.zoom_out_map,
                tooltip: 'Ganz Thüringen',
                onTap: () => controller.fit(region.geometry.outline.bounds, padding: _overviewPadding),
              ),
            ],
          ),
        ),
        Positioned(
          left: 8,
          bottom: 4,
          child: Text(
            '© OpenStreetMap-Mitwirkende',
            style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55)),
          ),
        ),
        // bottom: place card / tracking panel / start button
        Positioned(
          left: 0,
          right: _wide(context) ? null : 0,
          width: _wide(context) ? 460 + MediaQuery.paddingOf(context).left : null,
          bottom: 0,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            transitionBuilder: (child, a) => SlideTransition(
              position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a),
              child: FadeTransition(opacity: a, child: child),
            ),
            child: _focus.hasFocus
                ? const SizedBox.shrink(key: ValueKey('typing'))
                : selected != null
                ? PlaceCard(key: ValueKey(selected.id), place: selected, region: region)
                : tour != null
                ? TourCard(key: ValueKey('tour-${tour.number}'), tour: tour)
                : tracking.active
                ? const TrackingPanel(key: ValueKey('tracking'))
                : Padding(
                    key: const ValueKey('start'),
                    padding: const EdgeInsets.only(bottom: 22),
                    child: Center(
                      child: FloatingActionButton.extended(
                        heroTag: 'start-hike',
                        onPressed: () => startHike(context, ref),
                        icon: const Icon(Icons.hiking),
                        label: const Text('Wanderung starten'),
                      ),
                    ),
                  ),
          ),
        ),
        // search + filter
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SearchBar(
                  controller: _search,
                  focus: _focus,
                  filterActive: !filter.isDefault,
                  onChanged: ref.read(placeFilterProvider.notifier).setQuery,
                  onFilter: () => showFilterSheet(context),
                ),
                if (results.isNotEmpty || villageHits.isNotEmpty)
                  _Results(
                    results: results,
                    villages: villageHits,
                    query: _search.text,
                    region: region,
                    onPick: (p) {
                      _clearSearch();
                      ref.read(selectedPlaceIdProvider.notifier).select(p.id);
                    },
                    onPickVillage: (v) {
                      _clearSearch();
                      ref.read(selectedPlaceIdProvider.notifier).select(null);
                      final c = ref.read(mapControllerProvider);
                      c.animateTo(center: v.world, scale: math.max(c.scale, v.rank == 0 ? 7.0 : 10.0));
                    },
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar({
    required this.controller,
    required this.focus,
    required this.filterActive,
    required this.onChanged,
    required this.onFilter,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final bool filterActive;
  final ValueChanged<String> onChanged;
  final VoidCallback onFilter;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      elevation: 3,
      shadowColor: Colors.black26,
      color: cs.surface,
      borderRadius: BorderRadius.circular(28),
      child: Row(
        children: [
          const SizedBox(width: 14),
          Icon(Icons.search, color: cs.onSurfaceVariant),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focus,
              onChanged: onChanged,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: 'Burg, Stadt, Wasserfall …',
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 14),
              ),
            ),
          ),
          if (controller.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.close),
              onPressed: () {
                controller.clear();
                onChanged('');
              },
            ),
          IconButton(
            tooltip: 'Filter',
            onPressed: onFilter,
            icon: Badge(isLabelVisible: filterActive, smallSize: 8, child: const Icon(Icons.tune)),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _Results extends StatelessWidget {
  const _Results({
    required this.results,
    required this.villages,
    required this.query,
    required this.region,
    required this.onPick,
    required this.onPickVillage,
  });

  final List<Place> results;
  final List<Village> villages;
  final String query;
  final RegionData region;
  final ValueChanged<Place> onPick;
  final ValueChanged<Village> onPickVillage;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        elevation: 3,
        borderRadius: BorderRadius.circular(18),
        color: Theme.of(context).colorScheme.surface,
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.max(
              120,
              (MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom) * 0.9 - 90,
            ),
          ),
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 4),
            shrinkWrap: true,
            itemCount: results.length + villages.length,
            itemBuilder: (context, i) {
              // settlements whose name starts with the query come first: typing a village name means "go there"
              final nq = query
                  .trim()
                  .toLowerCase()
                  .replaceAll('ä', 'a')
                  .replaceAll('ö', 'o')
                  .replaceAll('ü', 'u')
                  .replaceAll('ß', 'ss');
              final top = villages.where((v) => v.search.startsWith(nq)).toList();
              final rest = villages.where((v) => !v.search.startsWith(nq)).toList();
              final Object item = i < top.length
                  ? top[i]
                  : i < top.length + results.length
                  ? results[i - top.length]
                  : rest[i - top.length - results.length];
              if (item is Village) {
                return ListTile(
                  dense: true,
                  leading: const CircleAvatar(radius: 14, child: Icon(Icons.location_city_outlined, size: 16)),
                  title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(item.kindLabel),
                  onTap: () => onPickVillage(item),
                );
              }
              final p = item as Place;
              return ListTile(
                dense: true,
                leading: CategoryIcon(region.categoryById[p.cat]),
                title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  [p.kind, p.where].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: p.star >= 2 ? Text('★' * p.star, style: const TextStyle(color: Color(0xffe0a640))) : null,
                onTap: () => onPick(p),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      shape: const CircleBorder(),
      elevation: 3,
      shadowColor: Colors.black26,
      child: IconButton(tooltip: tooltip, icon: Icon(icon), onPressed: onTap),
    );
  }
}

void showLocationDenied(BuildContext context, LocationAccess access, WidgetRef ref) {
  final text = switch (access) {
    LocationAccess.serviceOff => 'Standort ist ausgeschaltet. Bitte in den Einstellungen aktivieren.',
    LocationAccess.deniedForever => 'Standortzugriff wurde dauerhaft abgelehnt.',
    _ => 'Ohne Standortzugriff kann Roamly deine Position nicht anzeigen.',
  };
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(text),
      action: access == LocationAccess.denied
          ? null
          : SnackBarAction(label: 'Einstellungen', onPressed: () => ref.read(locationServiceProvider).openSettings()),
    ),
  );
}
