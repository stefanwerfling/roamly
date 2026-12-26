import 'dart:typed_data';
import 'dart:ui';

import '../../core/geo/latlng.dart';
import '../../core/geo/projection.dart';

/// Entry of `assets/regions/index.json`. New federal states / countries are added there.
class RegionInfo {
  const RegionInfo({
    required this.id,
    required this.name,
    required this.country,
    required this.center,
    required this.bbox,
    required this.baseAsset,
    required this.placesAsset,
    required this.categoriesAsset,
    required this.plansDir,
    this.tilesDir,
    this.villagesAsset,
  });

  final String id;
  final String name;
  final String country;
  final LatLng center;

  /// south, west, north, east
  final List<double> bbox;
  final String baseAsset;
  final String placesAsset;
  final String categoriesAsset;
  final String plansDir;

  /// Detail tiles (paths, tracks, small roads, forest, water, settlements); null when the region has none yet.
  final String? tilesDir;
  final String? villagesAsset;

  Projection get projection => Projection(lat0: center.lat, lon0: center.lon);

  factory RegionInfo.fromJson(Map<String, dynamic> j) => RegionInfo(
    id: j['id'] as String,
    name: j['name'] as String,
    country: j['country'] as String,
    center: LatLng.fromJson(j['center'] as Map<String, dynamic>),
    bbox: (j['bbox'] as List).map((e) => (e as num).toDouble()).toList(),
    baseAsset: j['base'] as String,
    placesAsset: j['places'] as String,
    categoriesAsset: j['categories'] as String,
    plansDir: j['plans'] as String,
    tilesDir: j['tiles'] as String?,
    villagesAsset: j['villages'] as String?,
  );
}

class PlaceCategory {
  const PlaceCategory({required this.id, required this.name, required this.color, required this.icon});

  final String id;
  final String name;
  final Color color;

  /// SVG path data on a 24×24 grid, stroked.
  final String icon;

  factory PlaceCategory.fromJson(Map<String, dynamic> j) => PlaceCategory(
    id: j['id'] as String,
    name: j['name'] as String,
    color: Color(int.parse((j['color'] as String).substring(1), radix: 16) | 0xff000000),
    icon: j['icon'] as String,
  );
}

/// A destination on the map (curated highlight, OSM place or hiking trail).
class Place {
  Place({
    required this.id,
    required this.name,
    required this.cat,
    required this.kind,
    required this.where,
    required this.lat,
    required this.lon,
    required this.star,
    required this.tier,
    required this.hours,
    required this.world,
    this.km,
    this.text,
    this.unesco = false,
    this.curated = false,
    this.tags = const [],
    this.trail,
    this.town,
    this.ele,
    this.pop,
    this.wiki,
    this.web,
    this.from,
    this.to,
  }) : search = _norm('$name $where');

  final String id;
  final String name;
  final String cat;
  final String? kind;
  final String where;
  final double lat;
  final double lon;

  /// 3 = eigener Ausflug, 2 = sehr lohnend, 1 = für unterwegs
  final int star;

  /// Visibility tier: 0 best highlights … 3 other OSM places (see map/layers/marker_layer.dart).
  final int tier;
  final double hours;
  final Offset world;
  final double? km;
  final String? text;
  final bool unesco;
  final bool curated;
  final List<String> tags;
  final String? trail;
  final String? town;
  final num? ele;
  final num? pop;
  final String? wiki;
  final String? web;
  final String? from;
  final String? to;
  final String search;

  LatLng get latLng => LatLng(lat, lon);

  /// https link of the Wikipedia article (`de:Erfurt` → https://de.wikipedia.org/wiki/Erfurt).
  Uri? get wikiUri {
    final w = wiki;
    if (w == null) return null;
    final i = w.indexOf(':');
    if (i < 0) return null;
    return Uri.https('${w.substring(0, i)}.wikipedia.org', '/wiki/${w.substring(i + 1).replaceAll(' ', '_')}');
  }

  static String _norm(String s) {
    const map = {'ä': 'a', 'ö': 'o', 'ü': 'u', 'ß': 'ss'};
    return s.toLowerCase().split('').map((c) => map[c] ?? c).join();
  }

  factory Place.fromJson(Map<String, dynamic> j, Projection proj) {
    final lat = (j['lat'] as num).toDouble(), lon = (j['lon'] as num).toDouble();
    return Place(
      id: j['id'] as String,
      name: j['n'] as String,
      cat: j['cat'] as String,
      kind: j['kind'] as String?,
      where: (j['ort'] as String?) ?? '',
      lat: lat,
      lon: lon,
      star: (j['star'] as num?)?.toInt() ?? 1,
      tier: (j['tier'] as num?)?.toInt() ?? 3,
      hours: (j['h'] as num?)?.toDouble() ?? 1,
      world: proj.project(lat, lon),
      km: (j['km'] as num?)?.toDouble(),
      text: j['t'] as String?,
      unesco: j['unesco'] == true,
      curated: j['curated'] == true,
      tags: (j['tags'] as List?)?.cast<String>() ?? const [],
      trail: j['trail'] as String?,
      town: j['town'] as String?,
      ele: j['ele'] as num?,
      pop: j['pop'] as num?,
      wiki: j['wiki'] as String?,
      web: j['web'] as String?,
      from: j['from'] as String?,
      to: j['to'] as String?,
    );
  }
}

/// Lines (or rings) in world coordinates, interleaved `[x0, y0, x1, y1, …]`, with their bounding box.
class Shape {
  Shape(this.lines, {this.name}) : bounds = _bounds(lines);

  final List<Float32List> lines;
  final String? name;
  final Rect bounds;

  static Rect _bounds(List<Float32List> lines) {
    var l = double.infinity, t = double.infinity, r = -double.infinity, b = -double.infinity;
    for (final p in lines) {
      for (var i = 0; i < p.length; i += 2) {
        if (p[i] < l) l = p[i];
        if (p[i] > r) r = p[i];
        if (p[i + 1] < t) t = p[i + 1];
        if (p[i + 1] > b) b = p[i + 1];
      }
    }
    return l.isFinite ? Rect.fromLTRB(l, t, r, b) : Rect.zero;
  }
}

class Trail {
  Trail({required this.id, required this.name, required this.net, required this.shape, this.km, this.sym});

  final String id;
  final String name;

  /// OSM network: iwn / nwn / rwn / lwn
  final String? net;
  final Shape shape;
  final double? km;
  final String? sym;
}

class PlanRef {
  const PlanRef({required this.id, required this.name, required this.world, required this.radius});

  final String id;
  final String name;
  final Offset world;

  /// Radius in world units.
  final double radius;
}

/// The decoded state map of a region.
class RegionGeometry {
  const RegionGeometry({
    required this.outline,
    required this.states,
    required this.kreise,
    required this.lakes,
    required this.parks,
    required this.rivers,
    required this.roads,
    required this.rail,
    required this.trails,
    required this.plans,
  });

  final Shape outline;
  final Shape states;
  final Shape kreise;
  final List<Shape> lakes;
  final List<Shape> parks;
  final List<Shape> rivers;

  /// motorway, trunk, primary, secondary
  final Map<String, Shape> roads;
  final Shape rail;
  final List<Trail> trails;
  final List<PlanRef> plans;
}

/// A town plan, loaded on demand. Layers: building, major, minor, pedestrian, path, rail, tram, water, waterway,
/// green, forest, cemetery, pitch, wall.
/// A named settlement (town, village, hamlet …) for labels and search.
class Village {
  Village({required this.name, required this.kind, required this.lat, required this.lon, required this.world, this.pop})
    : search = Place._norm(name);

  final String name;

  /// OSM place type: town, village, suburb, hamlet, isolated_dwelling.
  final String kind;
  final double lat, lon;
  final Offset world;
  final int? pop;
  final String search;

  /// 0 = town … 3 = hamlet; smaller ranks are labelled earlier when zooming in.
  int get rank => switch (kind) {
    'town' => 0,
    'village' => 1,
    'suburb' => 2,
    _ => 3,
  };

  String get kindLabel => switch (kind) {
    'town' => 'Stadt',
    'village' => 'Dorf',
    'suburb' => 'Ortsteil',
    'hamlet' => 'Weiler',
    _ => 'Siedlung',
  };

  factory Village.fromJson(Map<String, dynamic> j, Projection p) {
    final lat = (j['lat'] as num).toDouble(), lon = (j['lon'] as num).toDouble();
    return Village(
      name: j['n'] as String,
      kind: j['k'] as String,
      lat: lat,
      lon: lon,
      world: p.project(lat, lon),
      pop: j['pop'] as int?,
    );
  }
}

/// Key of the detail tile containing a coordinate (0.1° grid, as written by tool/import_osm_tiles.py).
String tileKeyOf(double lat, double lon) => '${(lon * 10 + 1e-9).floor()}_${(lat * 10 + 1e-9).floor()}';

class TownPlan {
  const TownPlan({required this.id, required this.name, required this.layers, required this.bounds});

  final String id;
  final String name;
  final Map<String, Shape> layers;
  final Rect bounds;
}

class RegionData {
  RegionData({
    required this.info,
    required this.projection,
    required this.categories,
    required this.places,
    required this.geometry,
    this.villages = const [],
    this.tileKeys = const {},
  }) : categoryById = {for (final c in categories) c.id: c},
       placeById = {for (final p in places) p.id: p},
       trailById = {for (final t in geometry.trails) t.id: t};

  final RegionInfo info;
  final Projection projection;
  final List<PlaceCategory> categories;
  final List<Place> places;
  final RegionGeometry geometry;
  final List<Village> villages;

  /// Detail tiles that exist for this region (see [tileKeyOf]).
  final Set<String> tileKeys;
  final Map<String, PlaceCategory> categoryById;
  final Map<String, Place> placeById;
  final Map<String, Trail> trailById;
}
