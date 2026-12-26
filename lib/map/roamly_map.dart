import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../core/geo/latlng.dart';
import '../data/regions/region_models.dart';
import 'layers/base_layer.dart';
import 'layers/marker_layer.dart';
import 'layers/raster_cache.dart';
import 'layers/track_layer.dart';
import 'map_controller.dart';
import 'map_style.dart';

/// A photo marker on the map.
class MapPhoto {
  const MapPhoto({required this.id, required this.world, required this.thumbPath});

  final String id;
  final Offset world;
  final String thumbPath;
}

/// The offline map: state map, town plans, trails, tracks, destinations, photos and own position.
class RoamlyMap extends StatefulWidget {
  const RoamlyMap({
    super.key,
    required this.region,
    required this.controller,
    required this.places,
    required this.loadPlan,
    this.loadTile,
    this.layers = const MapLayers(),
    this.selectedPlaceId,
    this.selectedTrailId,
    this.saved = const {},
    this.tracks = const [],
    this.photos = const [],
    this.location,
    this.locationAccuracyM = 0,
    this.heading,
    this.onPlaceTap,
    this.onPhotosTap,
    this.onEmptyTap,
  });

  final RegionData region;
  final MapController controller;
  final List<Place> places;
  final Future<TownPlan> Function(String id) loadPlan;

  /// Loads a detail tile by key (see [tileKeyOf]); null = no detail tiles.
  final Future<TownPlan> Function(String key)? loadTile;
  final MapLayers layers;
  final String? selectedPlaceId;
  final String? selectedTrailId;
  final Set<String> saved;
  final List<TrackLine> tracks;
  final List<MapPhoto> photos;
  final Offset? location;
  final double locationAccuracyM;
  final double? heading;
  final ValueChanged<Place>? onPlaceTap;
  final ValueChanged<List<MapPhoto>>? onPhotosTap;
  final VoidCallback? onEmptyTap;

  @override
  State<RoamlyMap> createState() => _RoamlyMapState();
}

class _RoamlyMapState extends State<RoamlyMap> with TickerProviderStateMixin {
  late BaseMapPaths _paths;
  final _markers = MarkerCache();
  final _plans = <String, PlanPaths>{};
  final _loading = <String>{};
  List<PlanPaths> _planList = const [];
  final _tiles = <String, PlanPaths>{};
  final _tileLoading = <String>{};
  List<PlanPaths> _tileList = const [];
  Set<String> _wantedTiles = const {};
  WorldRasterCache? _raster;

  /// Plans/tiles whose paths are still being built, a few milliseconds per turn of the event loop.
  final _building = <PlanPaths>[];
  Timer? _buildTimer;

  void _queueBuild(PlanPaths p) {
    _building.add(p);
    _buildTimer ??= Timer(Duration.zero, _buildSome);
  }

  void _buildSome() {
    _buildTimer = null;
    if (!mounted) return;
    final centre = widget.controller.center;
    final vp = widget.controller.viewport;
    // what is on screen first, then the nearest
    _building
      ..removeWhere((p) => !_plans.containsValue(p) && !_tiles.containsValue(p))
      ..sort((a, b) {
        final va = a.plan.bounds.overlaps(vp), vb = b.plan.bounds.overlaps(vp);
        if (va != vb) return va ? -1 : 1;
        return (a.plan.bounds.center - centre).distance.compareTo((b.plan.bounds.center - centre).distance);
      });
    final sw = Stopwatch()..start();
    var changed = false;
    while (_building.isNotEmpty && sw.elapsedMilliseconds < 6) {
      if (!_building.first.step()) {
        _building.removeAt(0);
        changed = true; // only finished plans/tiles change the picture (and the cached image)
      }
    }
    if (changed) {
      setState(() {
        _tileList = _tiles.values.toList();
        _planList = _plans.values.toList();
      });
    }
    if (_building.isNotEmpty) _buildTimer = Timer(const Duration(milliseconds: 4), _buildSome);
  }

  double _startScale = 1;
  Offset _lastFocal = Offset.zero;
  Offset? _doubleTapAt;
  bool _wasDark = false;

  @override
  void initState() {
    super.initState();
    _paths = BaseMapPaths(widget.region.geometry);
    widget.controller.attach(this);
    widget.controller.addListener(_watchPlans);
    // a map rebuilt with an existing controller (e.g. scrolled back into a list) gets no size/move event:
    // load the plans and detail tiles for the current view after the first layout
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _watchPlans();
    });
  }

  @override
  void didUpdateWidget(RoamlyMap old) {
    super.didUpdateWidget(old);
    if (old.region != widget.region) {
      _paths = BaseMapPaths(widget.region.geometry);
      _plans.clear();
      _planList = const [];
      _tiles.clear();
      _tileList = const [];
    }
    if (old.controller != widget.controller) {
      _raster?.dispose();
      _raster = null;
      old.controller
        ..removeListener(_watchPlans)
        ..detach(this);
      widget.controller
        ..attach(this)
        ..addListener(_watchPlans);
    }
  }

  @override
  void dispose() {
    _buildTimer?.cancel();
    _raster?.dispose();
    widget.controller
      ..removeListener(_watchPlans)
      ..detach(this);
    super.dispose();
  }

  static const _maxTiles = 30;

  /// Loads the detail tiles in view (plus a margin) once zoomed in far enough; drops far ones beyond [_maxTiles].
  void _watchTiles() {
    final load = widget.loadTile;
    final c = widget.controller;
    final keys = widget.region.tileKeys;
    if (load == null || keys.isEmpty || c.size == Size.zero || detailAreaAlpha(c.scale) <= 0) return;
    final vp = c.viewport;
    final proj = widget.region.projection;
    final nw = proj.unproject(vp.topLeft), se = proj.unproject(vp.bottomRight);
    final mLon = (se.lon - nw.lon) * 0.15, mLat = (nw.lat - se.lat) * 0.15;
    final x0 = ((nw.lon - mLon) * 10).floor(), x1 = ((se.lon + mLon) * 10).floor();
    final y0 = ((se.lat - mLat) * 10).floor(), y1 = ((nw.lat + mLat) * 10).floor();
    if ((x1 - x0 + 1) * (y1 - y0 + 1) > _maxTiles) return;
    final centre = proj.unproject(c.center);
    int byDist(String a, String b) => _tileDist(a, centre).compareTo(_tileDist(b, centre));
    final inView = <String>[
      for (var x = x0; x <= x1; x++)
        for (var y = y0; y <= y1; y++)
          if (keys.contains('${x}_$y')) '${x}_$y',
    ]..sort(byDist);
    // then the ring of neighbours, so panning across a tile border finds the details already there
    final ring = <String>[
      for (var x = x0 - 1; x <= x1 + 1; x++)
        for (var y = y0 - 1; y <= y1 + 1; y++)
          if ((x < x0 || x > x1 || y < y0 || y > y1) && keys.contains('${x}_$y')) '${x}_$y',
    ]..sort(byDist);
    final wanted = [...inView, if (inView.length + ring.length <= _maxTiles) ...ring];
    _wantedTiles = wanted.toSet();
    for (final key in wanted) {
      if (_tiles.containsKey(key) || _tileLoading.contains(key)) continue;
      if (_tileLoading.length >= 3) break;
      _tileLoading.add(key);
      load(key)
          .then((tile) {
            if (!mounted) return;
            setState(() {
              _queueBuild(_tiles[key] = PlanPaths.detail(tile));
              if (_tiles.length > _maxTiles) {
                final now = proj.unproject(widget.controller.center);
                // never drop a tile the current view wants (that reloads it at once, evicts the next, … forever);
                // among the rest the farthest goes first
                final far = _tiles.keys.where((k) => !_wantedTiles.contains(k)).toList()
                  ..sort((a, b) => _tileDist(b, now).compareTo(_tileDist(a, now)));
                for (final k in far.take(_tiles.length - _maxTiles)) {
                  _tiles.remove(k);
                }
              }
              _tileList = _tiles.values.toList();
            });
          })
          .whenComplete(() {
            _tileLoading.remove(key);
            // cached tiles complete as microtasks: go through the event loop so frames and input always get a turn
            if (mounted) Timer.run(() => mounted ? _watchTiles() : null);
          });
    }
  }

  static double _tileDist(String key, LatLng at) {
    final i = key.indexOf('_');
    final x = int.parse(key.substring(0, i)), y = int.parse(key.substring(i + 1));
    final dx = (x + 0.5) / 10 - at.lon, dy = (y + 0.5) / 10 - at.lat;
    return dx * dx + dy * dy;
  }

  /// Loads the plan of the town in view once zoomed in close enough.
  void _watchPlans() {
    _watchTiles();
    final c = widget.controller;
    if (c.scale < cityFrom - 1 || c.size == Size.zero) return;
    final vp = c.viewport;
    for (final ref in widget.region.geometry.plans) {
      final r = Rect.fromCircle(center: ref.world, radius: ref.radius * 1.1);
      if (!r.overlaps(vp) || _plans.containsKey(ref.id) || _loading.contains(ref.id)) continue;
      if (_loading.length >= 2) break;
      _loading.add(ref.id);
      widget
          .loadPlan(ref.id)
          .then((plan) {
            if (!mounted) return;
            setState(() {
              _queueBuild(_plans[ref.id] = PlanPaths(plan));
              while (_plans.length > 4) {
                // drop the one farthest from the view centre
                final centre = widget.controller.center;
                final far = _plans.values.reduce(
                  (a, b) => (a.plan.bounds.center - centre).distance > (b.plan.bounds.center - centre).distance ? a : b,
                );
                _plans.remove(far.plan.id);
              }
              _planList = _plans.values.toList();
            });
          })
          .whenComplete(() => _loading.remove(ref.id));
    }
  }

  void _onTapUp(TapUpDetails d) {
    final hit = _markers.hitTest(d.localPosition);
    if (hit != null) {
      widget.onPlaceTap?.call(hit);
    } else {
      widget.onEmptyTap?.call();
    }
  }

  /// Base map + town plans, drawn through the image cache (see [WorldRasterCache]).
  CustomPainter _cachedLayers(MapController c, MapStyle style, double metre) {
    final hasDetail = widget.loadTile != null && widget.region.tileKeys.isNotEmpty;
    CustomPainter layersFor(MapController cam) => StackedPainter([
      BaseLayerPainter(
        cam,
        paths: _paths,
        style: style,
        layers: widget.layers,
        tiles: _tileList,
        hasDetail: hasDetail,
        metre: metre,
      ),
      PlanLayerPainter(cam, plans: _planList, style: style, metre: metre),
    ]);
    final cache = _raster ??= WorldRasterCache(c);
    cache
      ..painterFor = layersFor
      ..contentKey = (_paths, _tileList, _planList, style, widget.layers)
      ..pixelRatio = MediaQuery.devicePixelRatioOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _raster?.update());
    return CachedLayerPainter(cache, layersFor(c), style.land);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (dark != _wasDark) {
      _markers.clearLabels();
      _wasDark = dark;
    }
    final style = dark ? MapStyle.darkStyle : MapStyle.light;
    final c = widget.controller;
    final metre = widget.region.projection.unitsPerMetre;
    // labels near the edge must not spill onto neighbouring widgets (e.g. in the track detail)
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest;
          WidgetsBinding.instance.addPostFrameCallback((_) => c.setSize(size));
          return Listener(
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) c.zoomAt(e.localPosition, math.pow(0.998, e.scrollDelta.dy).toDouble());
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: _onTapUp,
              onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
              onDoubleTap: () {
                final at = _doubleTapAt ?? size.center(Offset.zero);
                final target = c.toWorld(at);
                final s1 = c.scale * 2;
                // keep the tapped point under the finger
                final centre = target - (at - size.center(Offset.zero)) / s1;
                c.animateTo(center: centre, scale: s1, duration: const Duration(milliseconds: 300));
              },
              onScaleStart: (d) {
                c.stopAnimation();
                _startScale = c.scale;
                _lastFocal = d.localFocalPoint;
              },
              onScaleUpdate: (d) {
                final delta = d.localFocalPoint - _lastFocal;
                _lastFocal = d.localFocalPoint;
                if (d.pointerCount > 1 || d.scale != 1) {
                  final target = _startScale * d.scale;
                  c.zoomAt(d.localFocalPoint, target / c.scale);
                }
                c.panBy(delta);
              },
              onScaleEnd: (d) {
                if (d.pointerCount == 0) c.fling(d.velocity.pixelsPerSecond);
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(child: CustomPaint(painter: _cachedLayers(c, style, metre))),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: TrailLayerPainter(
                        c,
                        paths: _paths,
                        style: style,
                        showAll: widget.layers.trails,
                        selected: widget.selectedTrailId,
                      ),
                    ),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: TrackLayerPainter(c, tracks: widget.tracks, style: style),
                    ),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: MarkerLayerPainter(
                        camera: c,
                        places: widget.places,
                        categories: widget.region.categoryById,
                        style: style,
                        cache: _markers,
                        selected: widget.selectedPlaceId,
                        saved: widget.saved,
                        villages: widget.region.villages,
                      ),
                    ),
                  ),
                  if (widget.photos.isNotEmpty)
                    _PhotoLayer(controller: c, photos: widget.photos, onTap: widget.onPhotosTap),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: LocationLayerPainter(
                        camera: c,
                        style: style,
                        world: widget.location,
                        accuracyWorld: widget.locationAccuracyM * metre,
                        heading: widget.heading,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Photo thumbnails, clustered on a screen grid.
class _PhotoLayer extends StatelessWidget {
  const _PhotoLayer({required this.controller, required this.photos, this.onTap});

  final MapController controller;
  final List<MapPhoto> photos;
  final ValueChanged<List<MapPhoto>>? onTap;

  static const _size = 46.0;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final size = controller.size;
        // Greedy clustering: a photo joins the first cluster whose pin it would overlap, otherwise it starts its own.
        // Pins sit at their first photo, so they never overlap each other and don't jump around while panning.
        final clusters = <(Offset, List<MapPhoto>)>[];
        const minGap = _size + 10;
        for (final p in photos) {
          final s = controller.toScreen(p.world);
          if (s.dx < -_size || s.dy < -_size || s.dx > size.width + _size || s.dy > size.height + _size * 2) continue;
          final hit = clusters.indexWhere((c) => (c.$1.dx - s.dx).abs() < minGap && (c.$1.dy - s.dy).abs() < minGap);
          if (hit < 0) {
            clusters.add((s, [p]));
          } else {
            clusters[hit].$2.add(p);
          }
        }
        return Stack(
          children: [
            for (final (at, group) in clusters)
              Positioned(
                left: at.dx - _size / 2,
                top: at.dy - _size - 8,
                child: _PhotoPin(thumb: group.first.thumbPath, count: group.length, onTap: () => onTap?.call(group)),
              ),
          ],
        );
      },
    );
  }
}

class _PhotoPin extends StatelessWidget {
  const _PhotoPin({required this.thumb, required this.count, this.onTap});

  final String thumb;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const s = _PhotoLayer._size;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: s + 8,
        height: s + 8,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: s,
              height: s,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 6, offset: Offset(0, 2))],
              ),
              padding: const EdgeInsets.all(2.5),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(thumb),
                  fit: BoxFit.cover,
                  cacheWidth: 128,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xffcccccc)),
                ),
              ),
            ),
            if (count > 1)
              Positioned(
                right: 0,
                top: -6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: const Color(0xffc8553d), borderRadius: BorderRadius.circular(9)),
                  child: Text(
                    '$count',
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
