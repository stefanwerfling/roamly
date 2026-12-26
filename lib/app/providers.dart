import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../data/db/database.dart';
import '../data/models/contact.dart';
import '../data/models/photo.dart';
import '../data/models/saved_place.dart';
import '../data/models/track.dart';
import '../data/regions/region_models.dart';
import '../data/regions/region_repository.dart';
import '../data/repositories/drift_repositories.dart';
import '../data/repositories/repositories.dart';
import '../data/sync/sync_service.dart';
import '../features/partner/partner_sync.dart';
import '../features/photos/photo_service.dart';
import '../features/tracking/tracking_controller.dart';
import '../map/layers/base_layer.dart';
import '../map/map_controller.dart';
import '../services/app_paths.dart';
import '../services/identity_service.dart';
import '../services/location_service.dart';
import '../services/power_service.dart';
import '../services/step_service.dart';

// ---- infrastructure (override in tests) -----------------------------------------------------------------------------
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});
final trackRepositoryProvider = Provider<TrackRepository>((ref) => DriftTrackRepository(ref.watch(databaseProvider)));
final photoRepositoryProvider = Provider<PhotoRepository>((ref) => DriftPhotoRepository(ref.watch(databaseProvider)));
final savedPlaceRepositoryProvider = Provider<SavedPlaceRepository>(
  (ref) => DriftSavedPlaceRepository(ref.watch(databaseProvider)),
);

/// Local-only for now; swap for a real implementation once a backend exists.
final contactRepositoryProvider = Provider<ContactRepository>(
  (ref) => DriftContactRepository(ref.watch(databaseProvider)),
);
final identityServiceProvider = Provider<IdentityService>((ref) => IdentityService(const SecureSecretStore()));

/// Partner sync on the local network (started/stopped with the app's visibility by the home shell).
final partnerSyncProvider = Provider<PartnerSync>((ref) {
  final sync = PartnerSync(
    identities: ref.watch(identityServiceProvider),
    contacts: ref.watch(contactRepositoryProvider),
    tracks: ref.watch(trackRepositoryProvider),
    photos: ref.watch(photoRepositoryProvider),
    docsDir: AppPaths.instance.docs,
    onPhotosImported: () => ref.read(photoServiceProvider).exportOldToGallery(),
  );
  ref.onDispose(sync.dispose);
  return sync;
});
final syncServiceProvider = Provider<SyncService>((ref) => ref.watch(partnerSyncProvider));
final contactsProvider = StreamProvider<List<Contact>>((ref) => ref.watch(contactRepositoryProvider).watchAll());
final regionRepositoryProvider = Provider<RegionRepository>((ref) => RegionRepository());
final locationServiceProvider = Provider<LocationService>((ref) => LocationService());
final powerServiceProvider = Provider<PowerService>((ref) => PowerService());
final stepServiceProvider = Provider<StepService>((ref) => StepService());
final photoServiceProvider = Provider<PhotoService>((ref) => PhotoService(ref.watch(photoRepositoryProvider)));

// ---- region + map ---------------------------------------------------------------------------------------------------
final regionsProvider = FutureProvider<List<RegionInfo>>((ref) => ref.watch(regionRepositoryProvider).regions());

/// The region shown (Thüringen for now; later chosen by the user / by position).
final regionProvider = FutureProvider<RegionData>((ref) async {
  final regions = await ref.watch(regionsProvider.future);
  return ref.watch(regionRepositoryProvider).load(regions.first);
});

final mapControllerProvider = Provider<MapController>((ref) {
  final c = MapController();
  ref.onDispose(c.dispose);
  return c;
});

class MapSettings {
  const MapSettings({this.layers = const MapLayers(), this.photos = true, this.tracks = true});

  final MapLayers layers;
  final bool photos;
  final bool tracks;

  MapSettings copyWith({MapLayers? layers, bool? photos, bool? tracks}) =>
      MapSettings(layers: layers ?? this.layers, photos: photos ?? this.photos, tracks: tracks ?? this.tracks);
}

class MapSettingsNotifier extends Notifier<MapSettings> {
  @override
  MapSettings build() => const MapSettings();

  void set(MapSettings s) => state = s;
}

final mapSettingsProvider = NotifierProvider<MapSettingsNotifier, MapSettings>(MapSettingsNotifier.new);

// ---- filter / selection ---------------------------------------------------------------------------------------------
class PlaceFilter {
  const PlaceFilter({this.hiddenCats = const {}, this.tags = const {}, this.topOnly = false, this.query = ''});

  final Set<String> hiddenCats;
  final Set<String> tags;
  final bool topOnly;
  final String query;

  bool get isDefault => hiddenCats.isEmpty && tags.isEmpty && !topOnly;

  PlaceFilter copyWith({Set<String>? hiddenCats, Set<String>? tags, bool? topOnly, String? query}) => PlaceFilter(
    hiddenCats: hiddenCats ?? this.hiddenCats,
    tags: tags ?? this.tags,
    topOnly: topOnly ?? this.topOnly,
    query: query ?? this.query,
  );
}

class PlaceFilterNotifier extends Notifier<PlaceFilter> {
  @override
  PlaceFilter build() => const PlaceFilter();

  void toggleCat(String id) {
    final s = {...state.hiddenCats};
    s.contains(id) ? s.remove(id) : s.add(id);
    state = state.copyWith(hiddenCats: s);
  }

  void showOnly(Set<String> cats, Iterable<String> all) =>
      state = state.copyWith(hiddenCats: all.where((c) => !cats.contains(c)).toSet());

  void toggleTag(String tag) {
    final s = {...state.tags};
    s.contains(tag) ? s.remove(tag) : s.add(tag);
    state = state.copyWith(tags: s);
  }

  void setTopOnly(bool v) => state = state.copyWith(topOnly: v);

  void setQuery(String q) => state = state.copyWith(query: q);

  void reset() => state = PlaceFilter(query: state.query);
}

final placeFilterProvider = NotifierProvider<PlaceFilterNotifier, PlaceFilter>(PlaceFilterNotifier.new);

/// Places on the map after the filter, least important first (drawing order).
final filteredPlacesProvider = Provider<List<Place>>((ref) {
  final region = ref.watch(regionProvider).value;
  if (region == null) return const [];
  final f = ref.watch(placeFilterProvider);
  final list = region.places.where((p) {
    if (f.hiddenCats.contains(p.cat)) return false;
    if (f.topOnly && p.star < 2) return false;
    if (f.tags.isNotEmpty && !f.tags.every(p.tags.contains)) return false;
    return true;
  }).toList()..sort((a, b) => b.tier.compareTo(a.tier));
  return list;
});

/// Search hits (name / place), best first.
final searchResultsProvider = Provider<List<Place>>((ref) {
  final region = ref.watch(regionProvider).value;
  final q = ref.watch(placeFilterProvider.select((f) => f.query)).trim().toLowerCase();
  if (region == null || q.length < 2) return const [];
  final nq = q.replaceAll('ä', 'a').replaceAll('ö', 'o').replaceAll('ü', 'u').replaceAll('ß', 'ss');
  final hits = region.places.where((p) => p.search.contains(nq)).toList()
    ..sort((a, b) {
      final pa = a.search.startsWith(nq) ? 0 : 1, pb = b.search.startsWith(nq) ? 0 : 1;
      if (pa != pb) return pa - pb;
      if (a.tier != b.tier) return a.tier - b.tier;
      return a.name.compareTo(b.name);
    });
  return hits.take(30).toList();
});

/// Settlements matching the search (prefix matches first, then by size).
final villageResultsProvider = Provider<List<Village>>((ref) {
  final region = ref.watch(regionProvider).value;
  final q = ref.watch(placeFilterProvider.select((f) => f.query)).trim().toLowerCase();
  if (region == null || q.length < 2) return const [];
  final nq = q.replaceAll('ä', 'a').replaceAll('ö', 'o').replaceAll('ü', 'u').replaceAll('ß', 'ss');
  final hits = region.villages.where((v) => v.search.contains(nq)).toList()
    ..sort((a, b) {
      final pa = a.search.startsWith(nq) ? 0 : 1, pb = b.search.startsWith(nq) ? 0 : 1;
      if (pa != pb) return pa - pb;
      if (a.rank != b.rank) return a.rank - b.rank;
      return (b.pop ?? 0) - (a.pop ?? 0);
    });
  return hits.take(8).toList();
});

class SelectionNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) => state = id;
}

final selectedPlaceIdProvider = NotifierProvider<SelectionNotifier, String?>(SelectionNotifier.new);

// ---- persisted data -------------------------------------------------------------------------------------------------
final savedPlacesProvider = StreamProvider<List<SavedPlace>>(
  (ref) => ref.watch(savedPlaceRepositoryProvider).watchAll(),
);
final savedIdsProvider = Provider<Set<String>>(
  (ref) => {for (final s in ref.watch(savedPlacesProvider).value ?? const <SavedPlace>[]) s.placeId},
);
final tracksProvider = StreamProvider<List<Track>>((ref) => ref.watch(trackRepositoryProvider).watchAll());
final photosProvider = StreamProvider<List<Photo>>((ref) => ref.watch(photoRepositoryProvider).watchAll());
final trackPointsProvider = StreamProvider.family<List<TrackPoint>, String>(
  (ref, id) => ref.watch(trackRepositoryProvider).watchPoints(id),
);
final trackPhotosProvider = StreamProvider.family<List<Photo>, String>(
  (ref, id) => ref.watch(photoRepositoryProvider).watchForTrack(id),
);

// ---- location / tracking --------------------------------------------------------------------------------------------
/// The one owner of the GPS stream.
///
/// geolocator keeps a single position stream per app: a second `getPositionStream` call returns the stream that is
/// already open, whatever settings it asks for. So the blue dot and the hike recording must never listen at the same
/// time, or the recording silently runs without its foreground service (and stops with the screen off). This class
/// switches between the two: recording (foreground service) > blue dot (only while the app is visible) > nothing.
class LocationNotifier extends Notifier<Position?> {
  @override
  Position? build() {
    ref.onDispose(() => _sub?.cancel());
    return null;
  }

  StreamSubscription<Position>? _sub;
  _GpsMode _mode = _GpsMode.off;
  bool _follow = false;
  bool _background = false;
  void Function(Position)? _onRecord;
  Future<void> _switching = Future.value();

  /// Starts following the position (after the user asked for it, so the permission prompt has context).
  Future<LocationAccess> follow() async {
    final svc = ref.read(locationServiceProvider);
    final access = await svc.ensureAccess();
    if (access != LocationAccess.granted) return access;
    if (_mode != _GpsMode.recording) state = await svc.current() ?? state;
    _follow = true;
    await _apply();
    return access;
  }

  /// Silently starts if permission was granted before.
  Future<void> resumeIfAllowed() async {
    if (await ref.read(locationServiceProvider).hasAccess()) await follow();
  }

  /// Switches to the recording stream (foreground service on Android); every fix goes to [onPosition].
  Future<void> startRecording(void Function(Position) onPosition) {
    _onRecord = onPosition;
    return _apply();
  }

  /// Back to the blue dot (or off).
  Future<void> stopRecording() {
    _onRecord = null;
    return _apply();
  }

  /// The blue dot pauses while the app is in the background; a recording keeps running.
  void setBackground(bool background) {
    if (_background == background) return;
    _background = background;
    _apply();
  }

  _GpsMode get _wanted => _onRecord != null
      ? _GpsMode.recording
      : _follow && !_background
      ? _GpsMode.watching
      : _GpsMode.off;

  Future<void> _apply() => _switching = _switching.then((_) async {
    final want = _wanted;
    if (want == _mode) return;
    _mode = want;
    final old = _sub;
    _sub = null;
    // Cancelling the last listener closes geolocator's cached stream, so the next call opens a fresh one with the
    // right settings.
    await old?.cancel();
    if (want == _GpsMode.off) return;
    final svc = ref.read(locationServiceProvider);
    final stream = want == _GpsMode.recording ? svc.track() : svc.watch();
    _sub = stream.listen((p) {
      state = p;
      if (_mode == _GpsMode.recording) _onRecord?.call(p);
    }, onError: (_) {});
  });
}

enum _GpsMode { off, watching, recording }

final locationProvider = NotifierProvider<LocationNotifier, Position?>(LocationNotifier.new);

final trackingProvider = NotifierProvider<TrackingController, TrackingState>(TrackingController.new);
