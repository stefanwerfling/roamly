import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../../core/geo/polyline.dart';
import '../../core/geo/projection.dart';
import 'region_models.dart';

/// Loads region assets (offline map data from OpenStreetMap) and decodes them off the UI isolate.
class RegionRepository {
  RegionRepository({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  final AssetBundle _bundle;
  final _plans = <String, TownPlan>{};
  final _planOrder = <String>[];
  static const _planCacheSize = 4;
  final _tiles = <String, TownPlan>{};
  final _tileOrder = <String>[];
  static const _tileCacheSize = 32;

  Future<List<RegionInfo>> regions() async {
    final j = jsonDecode(await _bundle.loadString('assets/regions/index.json')) as Map<String, dynamic>;
    return (j['regions'] as List).map((e) => RegionInfo.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<RegionData> load(RegionInfo info) async {
    final proj = info.projection;
    final (baseStr, placesStr, catStr, villagesStr, tilesStr) = await (
      _bundle.loadString(info.baseAsset, cache: false),
      _bundle.loadString(info.placesAsset, cache: false),
      _bundle.loadString(info.categoriesAsset),
      _optional(info.villagesAsset),
      _optional(info.tilesDir == null ? null : '${info.tilesDir}index.json'),
    ).wait;
    final lat0 = proj.lat0, lon0 = proj.lon0, k = proj.k;
    final (geometry, places, villages) = await Isolate.run(() {
      final p = Projection(lat0: lat0, lon0: lon0, k: k);
      return (
        decodeBase(jsonDecode(baseStr) as Map<String, dynamic>, p),
        decodePlaces(placesStr, p),
        villagesStr == null ? const <Village>[] : decodeVillages(villagesStr, p),
      );
    });
    final tileKeys = tilesStr == null
        ? const <String>{}
        : {for (final t in (jsonDecode(tilesStr) as Map<String, dynamic>)['tiles'] as List) t as String};
    final categories = ((jsonDecode(catStr) as Map<String, dynamic>)['categories'] as List)
        .map((e) => PlaceCategory.fromJson(e as Map<String, dynamic>))
        .toList();
    return RegionData(
      info: info,
      projection: proj,
      categories: categories,
      places: places,
      geometry: geometry,
      villages: villages,
      tileKeys: tileKeys,
    );
  }

  Future<String?> _optional(String? asset) async {
    if (asset == null) return null;
    try {
      return await _bundle.loadString(asset, cache: false);
    } catch (_) {
      return null;
    }
  }

  /// Detail tile by key (see [tileKeyOf]), cached (LRU). Same format as a town plan.
  Future<TownPlan> tile(RegionInfo info, String key) async {
    final hit = _tiles[key];
    if (hit != null) {
      _tileOrder
        ..remove(key)
        ..add(key);
      return hit;
    }
    final str = await _bundle.loadString('${info.tilesDir}$key.json', cache: false);
    final proj = info.projection;
    final lat0 = proj.lat0, lon0 = proj.lon0, k = proj.k;
    final tile = await Isolate.run(() => decodePlan(str, Projection(lat0: lat0, lon0: lon0, k: k)));
    _tiles[key] = tile;
    _tileOrder.add(key);
    while (_tileOrder.length > _tileCacheSize) {
      _tiles.remove(_tileOrder.removeAt(0));
    }
    return tile;
  }

  /// Town plan by slug, cached (LRU over the last few).
  Future<TownPlan> plan(RegionInfo info, String id) async {
    final hit = _plans[id];
    if (hit != null) {
      _planOrder
        ..remove(id)
        ..add(id);
      return hit;
    }
    final str = await _bundle.loadString('${info.plansDir}$id.json', cache: false);
    final proj = info.projection;
    final lat0 = proj.lat0, lon0 = proj.lon0, k = proj.k;
    final plan = await Isolate.run(() => decodePlan(str, Projection(lat0: lat0, lon0: lon0, k: k)));
    _plans[id] = plan;
    _planOrder.add(id);
    while (_planOrder.length > _planCacheSize) {
      _plans.remove(_planOrder.removeAt(0));
    }
    return plan;
  }

  // ---- decoding (pure, run in isolates; public for tests) ----------------------------------------------------------

  static Float32List decodeLine(String s, double unit, Projection p) => p.projectLonLat(Polyline.decodeLonLat(s, unit));

  static Shape decodeShape(List<dynamic> lines, double unit, Projection p, {String? name}) =>
      Shape([for (final s in lines) decodeLine(s as String, unit, p)], name: name);

  static RegionGeometry decodeBase(Map<String, dynamic> j, Projection p) {
    final unit = (j['unit'] as num).toDouble();
    Shape shape(String key) => decodeShape(j[key] as List, unit, p);
    List<Shape> named(String key, String linesKey) => [
      for (final e in j[key] as List)
        decodeShape((e as Map<String, dynamic>)[linesKey] as List, unit, p, name: e['n'] as String?),
    ];
    return RegionGeometry(
      outline: shape('outline'),
      states: shape('states'),
      kreise: shape('kreise'),
      lakes: named('lakes', 'rings'),
      parks: named('parks', 'rings'),
      rivers: named('rivers', 'lines'),
      roads: {
        for (final e in (j['roads'] as Map<String, dynamic>).entries) e.key: decodeShape(e.value as List, unit, p),
      },
      rail: shape('rail'),
      trails: [
        for (final t in j['trails'] as List)
          Trail(
            id: t['id'] as String,
            name: t['n'] as String,
            net: t['net'] as String?,
            km: (t['km'] as num?)?.toDouble(),
            sym: t['sym'] as String?,
            shape: decodeShape(t['lines'] as List, unit, p, name: t['n'] as String),
          ),
      ],
      plans: [
        for (final e in j['plans'] as List)
          PlanRef(
            id: e['id'] as String,
            name: e['n'] as String,
            world: p.project((e['lat'] as num).toDouble(), (e['lon'] as num).toDouble()),
            radius: (e['r'] as num).toDouble() * p.unitsPerMetre,
          ),
      ],
    );
  }

  static List<Place> decodePlaces(String str, Projection p) {
    final j = jsonDecode(str) as Map<String, dynamic>;
    return [for (final e in j['places'] as List) Place.fromJson(e as Map<String, dynamic>, p)];
  }

  static List<Village> decodeVillages(String str, Projection p) {
    final j = jsonDecode(str) as Map<String, dynamic>;
    return [for (final e in j['villages'] as List) Village.fromJson(e as Map<String, dynamic>, p)];
  }

  static TownPlan decodePlan(String str, Projection p) {
    final j = jsonDecode(str) as Map<String, dynamic>;
    final unit = (j['unit'] as num).toDouble();
    final layers = <String, Shape>{
      for (final e in (j['layers'] as Map<String, dynamic>).entries) e.key: decodeShape(e.value as List, unit, p),
    };
    var bounds = Rect.zero;
    for (final s in layers.values) {
      if (s.bounds.isEmpty) continue;
      bounds = bounds.isEmpty ? s.bounds : bounds.expandToInclude(s.bounds);
    }
    return TownPlan(id: j['id'] as String, name: j['n'] as String, layers: layers, bounds: bounds);
  }
}
