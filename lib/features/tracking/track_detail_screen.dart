import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../app/providers.dart';
import '../../core/geo/geo_math.dart';
import '../../data/models/contact.dart';
import '../../data/models/photo.dart';
import '../../data/regions/region_models.dart';
import '../../data/models/track.dart';
import '../../map/layers/track_layer.dart';
import '../../map/map_controller.dart';
import '../../map/roamly_map.dart';
import '../../services/app_paths.dart';
import '../photos/photo_viewer.dart';
import '../places/map_screen.dart' show segmentsOf, mapPhotosOf;
import 'gpx.dart';
import 'route_image.dart';
import 'tracks_screen.dart' show formatDate;

final _trackProvider = FutureProvider.family<Track?, String>((ref, id) {
  ref.watch(tracksProvider); // refresh on changes
  return ref.watch(trackRepositoryProvider).byId(id);
});

class TrackDetailScreen extends ConsumerStatefulWidget {
  const TrackDetailScreen({super.key, required this.trackId});

  final String trackId;

  @override
  ConsumerState<TrackDetailScreen> createState() => _TrackDetailScreenState();
}

class _TrackDetailScreenState extends ConsumerState<TrackDetailScreen> {
  final _map = MapController();
  bool _fitted = false, _fittedOthers = false;
  bool _onlyFavorites = false;

  /// Opens the preview of the hike picture (square light map with all lines + figures) to share it.
  Future<void> _shareRouteImage({
    required Track t,
    required List<Track> others,
    required List<TrackLine> lines,
    required List<MapPhoto> photos,
    required RegionData region,
    required String Function(String?) nameOf,
    required String? placeName,
  }) async {
    Rect? bounds;
    for (final l in lines) {
      for (final s in l.segments) {
        for (final o in s) {
          final r = Rect.fromCenter(center: o, width: 0, height: 0);
          bounds = bounds == null ? r : bounds.expandToInclude(r);
        }
      }
    }
    if (bounds == null) return;
    final safe = t.name.replaceAll(RegExp(r'[^\w\-äöüÄÖÜß ]'), '').trim().replaceAll(' ', '_');
    final avg = t.movingS > 0 ? t.distanceM / t.movingS * 3.6 : 0.0;
    final controller = MapController();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => RouteImagePreview(
          controller: controller,
          tempDir: AppPaths.instance.temp,
          bounds: bounds!.inflate(0.3),
          buildMap: (context) => RoamlyMap(
            region: region,
            controller: controller,
            places: const [],
            loadPlan: (id) => ref.read(regionRepositoryProvider).plan(region.info, id),
            loadTile: (key) => ref.read(regionRepositoryProvider).tile(region.info, key),
            tracks: lines,
            photos: photos,
          ),
          title: t.name,
          subtitle: [formatDate(t.startedAt), ?placeName].join(' · '),
          legend: others.isEmpty
              ? const []
              : [
                  for (final x in [t, ...others])
                    (
                      color: x.isMine ? const Color(0xff7656b8) : const Color(0xff1f8a86),
                      text: '${x.isMine ? 'Ich' : nameOf(x.ownerId)} · ${GeoMath.formatDistance(x.distanceM)}',
                    ),
                ],
          stats: [
            (value: GeoMath.formatDistance(t.distanceM), label: 'Strecke'),
            (value: GeoMath.formatDuration(Duration(seconds: t.movingS)), label: 'Zeit'),
            (value: '${t.ascentM.round()} m', label: 'Aufstieg'),
            (value: avg.toStringAsFixed(1).replaceAll('.', ','), label: 'Ø km/h'),
          ],
          fileName: safe.isEmpty ? 'wanderung' : safe,
          onShare: (png) => SharePlus.instance.share(
            ShareParams(
              files: [XFile(png.path, mimeType: 'image/png')],
              text: t.name,
            ),
          ),
        ),
      ),
    );
    controller.dispose();
  }

  Future<void> _rename(Track t) async {
    final c = TextEditingController(text: t.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Name der Wanderung'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('Speichern')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await ref.read(trackRepositoryProvider).save(t.copyWith(name: name));
  }

  Future<void> _export(Track t, List<TrackPoint> pts, List<Photo> photos) async {
    final safe = t.name.replaceAll(RegExp(r'[^\w\-äöüÄÖÜß ]'), '').trim().replaceAll(' ', '_');
    final file = File(p.join(AppPaths.instance.temp, '${safe.isEmpty ? 'wanderung' : safe}.gpx'));
    await file.writeAsString(Gpx.build(t, pts, photos: photos));
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/gpx+xml')],
        subject: t.name,
      ),
    );
  }

  Future<void> _delete(Track t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Wanderung löschen?'),
        content: const Text('Die Fotos bleiben erhalten.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Löschen')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(trackRepositoryProvider).delete(t.id);
    if (mounted) context.pop();
  }

  Future<void> _addPhotos(Track t, List<TrackPoint> pts) async {
    final svc = ref.read(photoServiceProvider);
    final files = await svc.pickFromGallery();
    for (final f in files) {
      await svc.add(f, trackId: t.id, placeId: t.placeId, trackPoints: pts);
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(_trackProvider(widget.trackId)).value;
    final pts = ref.watch(trackPointsProvider(widget.trackId)).value ?? const <TrackPoint>[];
    final ownPhotos = ref.watch(trackPhotosProvider(widget.trackId)).value ?? const <Photo>[];
    final region = ref.watch(regionProvider).value;
    final contacts = {for (final c in ref.watch(contactsProvider).value ?? const <Contact>[]) c.id: c};
    // the other track(s) of a shared hike
    final others = track?.hikeId == null
        ? const <Track>[]
        : [
            for (final t in ref.watch(tracksProvider).value ?? const <Track>[])
              if (t.hikeId == track!.hikeId && t.id != track.id) t,
          ];
    final photos = [...ownPhotos, for (final o in others) ...?ref.watch(trackPhotosProvider(o.id)).value]
      ..sort((a, b) => a.takenAt.compareTo(b.takenAt));
    String nameOf(String? owner) => owner == null ? 'Du' : (contacts[owner]?.name ?? 'Partner');
    final theme = Theme.of(context);
    if (track == null || region == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final segments = segmentsOf(pts, region);
    final otherLines = [
      for (final o in others)
        TrackLine(
          id: o.id,
          segments: segmentsOf(ref.watch(trackPointsProvider(o.id)).value ?? const [], region),
          partner: !o.isMine,
        ),
    ];
    final othersReady = otherLines.any((l) => l.segments.isNotEmpty);
    if (pts.isNotEmpty && (!_fitted || (othersReady && !_fittedOthers))) {
      _fitted = true;
      _fittedOthers = othersReady;
      var r = Rect.fromCenter(center: segments.first.first, width: 0, height: 0);
      for (final s in [...segments, for (final l in otherLines) ...l.segments]) {
        for (final o in s) {
          r = r.expandToInclude(Rect.fromCenter(center: o, width: 0, height: 0));
        }
      }
      // photo pins stand above their point, so leave room at the top
      _map.fit(r.inflate(2), padding: const EdgeInsets.fromLTRB(36, 76, 36, 28), maxScale: 60, animate: false);
    }
    final place = track.placeId == null ? null : region.placeById[track.placeId];
    final avg = track.movingS > 0 ? track.distanceM / track.movingS * 3.6 : 0.0;
    final favCount = photos.where((p) => p.favorite).length;
    final shown = _onlyFavorites && favCount > 0 ? photos.where((p) => p.favorite).toList() : photos;
    Widget stat(String v, String l) => Column(
      children: [
        Text(v, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        Text(l, style: theme.textTheme.labelSmall),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(track.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Teilen',
            icon: const Icon(Icons.share_outlined),
            onSelected: (v) => switch (v) {
              'image' => _shareRouteImage(
                t: track,
                others: others,
                lines: [
                  ...otherLines,
                  TrackLine(id: track.id, segments: segments, highlighted: true, partner: !track.isMine),
                ],
                photos: mapPhotosOf(photos, region),
                region: region,
                nameOf: nameOf,
                placeName: place?.name,
              ),
              'favorites' => sharePhotos(photos.where((p) => p.favorite).toList(), text: track.name),
              'photos' => sharePhotos(photos, text: track.name),
              'gpx' => _export(track, pts, photos),
              _ => null,
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'image',
                enabled: pts.isNotEmpty,
                child: const ListTile(leading: Icon(Icons.map_outlined), title: Text('Wanderweg als Bild')),
              ),
              PopupMenuItem(
                value: 'favorites',
                enabled: photos.any((p) => p.favorite),
                child: ListTile(
                  leading: const Icon(Icons.star_outline_rounded),
                  title: Text('Favoriten (${photos.where((p) => p.favorite).length})'),
                ),
              ),
              PopupMenuItem(
                value: 'photos',
                enabled: photos.isNotEmpty,
                child: ListTile(
                  leading: const Icon(Icons.photo_library_outlined),
                  title: Text('Alle Fotos (${photos.length})'),
                ),
              ),
              const PopupMenuItem(
                value: 'gpx',
                child: ListTile(leading: Icon(Icons.route_outlined), title: Text('GPX-Datei')),
              ),
            ],
          ),
          if (track.isMine)
            PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'rename' => _rename(track),
                'delete' => _delete(track),
                _ => null,
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Umbenennen')),
                PopupMenuItem(value: 'delete', child: Text('Löschen')),
              ],
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          children: [
            SizedBox(
              height: math.min(320, MediaQuery.sizeOf(context).height * 0.5),
              child: pts.isEmpty
                  ? const Center(child: Text('Keine GPS-Punkte aufgezeichnet.'))
                  : RoamlyMap(
                      region: region,
                      controller: _map,
                      places: const [],
                      loadPlan: (id) => ref.read(regionRepositoryProvider).plan(region.info, id),
                      loadTile: (key) => ref.read(regionRepositoryProvider).tile(region.info, key),
                      tracks: [
                        ...otherLines,
                        TrackLine(id: track.id, segments: segments, highlighted: true, partner: !track.isMine),
                      ],
                      photos: mapPhotosOf(photos, region),
                      onPhotosTap: (list) => context.push(
                        '/photos',
                        extra: PhotoViewerArgs(photos, photos.indexWhere((p) => p.id == list.first.id)),
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(
                [
                  formatDate(track.startedAt),
                  if (place != null) place.name,
                  if (!track.isMine) 'aufgezeichnet von ${nameOf(track.ownerId)}',
                ].join(' · '),
                style: theme.textTheme.bodySmall,
              ),
            ),
            if (others.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    for (final t in [track, ...others])
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 18,
                            height: 4,
                            decoration: BoxDecoration(
                              color: t.isMine ? const Color(0xff7656b8) : const Color(0xff1f8a86),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${nameOf(t.ownerId)} · ${GeoMath.formatDistance(t.distanceM)}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  stat(GeoMath.formatDistance(track.distanceM), 'Strecke'),
                  stat(GeoMath.formatDuration(Duration(seconds: track.movingS)), 'Zeit'),
                  stat('${track.ascentM.round()} m', 'Aufstieg'),
                  stat('${track.descentM.round()} m', 'Abstieg'),
                  stat(avg.toStringAsFixed(1).replaceAll('.', ','), 'Ø km/h'),
                ],
              ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              child: Row(
                children: [
                  Expanded(child: Text('Fotos (${photos.length})', style: theme.textTheme.titleSmall)),
                  if (favCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: FilterChip(
                        avatar: Icon(
                          Icons.star_rounded,
                          size: 18,
                          color: _onlyFavorites ? null : const Color(0xffe0a640),
                        ),
                        label: Text('$favCount'),
                        tooltip: 'Nur Favoriten',
                        selected: _onlyFavorites,
                        showCheckmark: false,
                        onSelected: (v) => setState(() => _onlyFavorites = v),
                      ),
                    ),
                  if (track.isMine)
                    TextButton.icon(
                      onPressed: () => _addPhotos(track, pts),
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('Aus Galerie'),
                    ),
                ],
              ),
            ),
            if (photos.isNotEmpty && favCount == 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text('Tipp: Foto gedrückt halten markiert es als Favorit.', style: theme.textTheme.bodySmall),
              ),
            if (photos.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Text(
                  'Fotos aus der Galerie werden anhand ihrer GPS-Daten oder der Aufnahmezeit auf der Strecke platziert.',
                ),
              )
            else
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 120,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                ),
                itemCount: shown.length,
                itemBuilder: (context, i) => GestureDetector(
                  onTap: () => context.push('/photos', extra: PhotoViewerArgs(shown, i)),
                  onLongPress: () {
                    HapticFeedback.selectionClick();
                    ref.read(photoRepositoryProvider).setFavorite(shown[i].id, !shown[i].favorite);
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(
                          File(AppPaths.instance.abs(shown[i].thumbPath)),
                          fit: BoxFit.cover,
                          cacheWidth: 240,
                        ),
                      ),
                      if (shown[i].favorite)
                        const Positioned(
                          left: 4,
                          top: 4,
                          child: Icon(
                            Icons.star_rounded,
                            size: 24,
                            color: Color(0xffffc83d),
                            shadows: [Shadow(blurRadius: 4, color: Color(0x99000000))],
                          ),
                        ),
                      if (!shown[i].isMine)
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: CircleAvatar(
                            radius: 11,
                            backgroundColor: const Color(0xff1f8a86),
                            foregroundColor: Colors.white,
                            child: Text(
                              contacts[shown[i].ownerId]?.initial ?? '?',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
