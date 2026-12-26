import 'dart:convert';

import 'package:flutter/services.dart';

import '../../core/geo/polyline.dart';

/// A numbered point of a tour: A = start/parking, 1, 2, … stops; [photo] = recommended photo spot.
class TourPoint {
  const TourPoint({required this.label, required this.name, this.photo = false, this.lat, this.lon});

  final String label;
  final String name;
  final bool photo;
  final double? lat, lon;

  bool get located => lat != null && lon != null;

  factory TourPoint.fromJson(Map<String, dynamic> j) => TourPoint(
    label: (j['label'] as String?) ?? '·',
    name: j['name'] as String,
    photo: j['photo'] == true,
    lat: (j['lat'] as num?)?.toDouble(),
    lon: (j['lon'] as num?)?.toDouble(),
  );
}

enum TourLevel { leicht, mittel, anspruchsvoll }

/// A suggested hike (from our tour collection): texts, key figures and the numbered points.
class Tour {
  const Tour({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.summary,
    required this.route,
    required this.distanceKm,
    required this.duration,
    required this.tags,
    required this.loop,
    required this.parkingName,
    required this.parkingAddress,
    required this.points,
    this.path = const [],
    this.pathSource,
  });

  final int number;
  final String title;
  final String subtitle;
  final String summary;
  final String route;
  final double distanceKm;

  /// "h:mm"
  final String duration;
  final Set<String> tags;
  final bool loop;
  final String parkingName;
  final String parkingAddress;
  final List<TourPoint> points;

  /// The walked way as (lat, lon), from the published tour (komoot) or routed along OSM foot paths. Empty = unknown.
  final List<(double, double)> path;

  /// 'komoot' (exact published route) or 'osm' (routed through the points).
  final String? pathSource;

  /// Id used in the Merkliste (shares the table with saved places).
  String get savedId => 'tour:$number';

  List<TourPoint> get located => [
    for (final p in points)
      if (p.located) p,
  ];

  TourPoint? get start => located.isEmpty ? null : located.first;

  /// By length: up to 6 km easy, up to 11 km medium, longer demanding.
  TourLevel? get level => distanceKm <= 0
      ? null
      : distanceKm <= 6
      ? TourLevel.leicht
      : distanceKm <= 11
      ? TourLevel.mittel
      : TourLevel.anspruchsvoll;

  String get distanceText => distanceKm <= 0 ? '– km' : '${distanceKm.toStringAsFixed(1).replaceAll('.', ',')} km';

  String get durationText {
    if (duration.isEmpty) return '– h';
    final parts = duration.split(':');
    if (parts.length != 2) return duration;
    final h = int.tryParse(parts[0]) ?? 0, m = int.tryParse(parts[1]) ?? 0;
    return h == 0 ? '$m min' : '$h:${m.toString().padLeft(2, '0')} h';
  }

  factory Tour.fromJson(Map<String, dynamic> j) {
    final parking = (j['parking'] as Map?)?.cast<String, dynamic>() ?? const {};
    return Tour(
      number: (j['number'] as num).toInt(),
      title: j['title'] as String,
      subtitle: (j['subtitle'] as String?) ?? '',
      summary: (j['summary'] as String?) ?? '',
      route: (j['route'] as String?) ?? '',
      distanceKm: (j['distanceKm'] as num?)?.toDouble() ?? 0,
      duration: (j['duration'] as String?) ?? '',
      tags: {...?(j['tags'] as List?)?.cast<String>()},
      loop: j['loop'] != false,
      parkingName: (parking['name'] as String?) ?? '',
      parkingAddress: (parking['address'] as String?) ?? '',
      points: [for (final w in (j['waypoints'] as List? ?? const [])) TourPoint.fromJson((w as Map).cast())],
      path: decodePath(j['path'] as String?),
      pathSource: j['pathSource'] as String?,
    );
  }

  static Future<List<Tour>> load([AssetBundle? bundle]) async {
    final str = await (bundle ?? rootBundle).loadString('assets/tours/tours.json');
    return [for (final t in jsonDecode(str) as List) Tour.fromJson((t as Map).cast())]
      ..sort((a, b) => a.number.compareTo(b.number));
  }

  /// Polyline string (1e-5 degrees, longitude first, as in the region assets) to (lat, lon).
  static List<(double, double)> decodePath(String? s) {
    if (s == null || s.isEmpty) return const [];
    final ll = Polyline.decodeLonLat(s, 1e5);
    return [for (var i = 0; i + 1 < ll.length; i += 2) (ll[i + 1], ll[i])];
  }
}
