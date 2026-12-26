import '../../data/models/photo.dart';
import '../../data/models/syncable.dart';
import '../../data/models/track.dart';

/// A position at a time (summaries carry one about every 30 s).
class TimedPoint {
  const TimedPoint(this.time, this.lat, this.lon);

  final DateTime time;
  final double lat, lon;

  List<Object> toJson() => [time.millisecondsSinceEpoch ~/ 1000, _r(lat), _r(lon)];

  factory TimedPoint.fromJson(List<dynamic> j) => TimedPoint(
    DateTime.fromMillisecondsSinceEpoch((j[0] as num).toInt() * 1000),
    (j[1] as num).toDouble(),
    (j[2] as num).toDouble(),
  );

  static double _r(double v) => (v * 1e5).round() / 1e5;
}

/// What a phone tells its partner about one of its own tracks: enough to recognise a shared hike, not the full track.
class TrackSummary {
  const TrackSummary({
    required this.id,
    required this.name,
    required this.startedAt,
    required this.endedAt,
    required this.updatedAt,
    this.deletedAt,
    this.points = const [],
  });

  final String id;
  final String name;
  final DateTime startedAt;
  final DateTime endedAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final List<TimedPoint> points;

  bool get deleted => deletedAt != null;

  /// Samples the points at most every [every].
  factory TrackSummary.of(Track t, List<TrackPoint> pts, {Duration every = const Duration(seconds: 30)}) {
    final sampled = <TimedPoint>[];
    DateTime? last;
    for (var i = 0; i < pts.length; i++) {
      final p = pts[i];
      if (last == null || p.time.difference(last) >= every || i == pts.length - 1) {
        sampled.add(TimedPoint(p.time, p.lat, p.lon));
        last = p.time;
      }
    }
    return TrackSummary(
      id: t.id,
      name: t.name,
      startedAt: t.startedAt,
      endedAt: t.endedAt ?? (pts.isEmpty ? t.startedAt : pts.last.time),
      updatedAt: t.updatedAt,
      deletedAt: t.deletedAt,
      points: t.deletedAt == null ? sampled : const [],
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'endedAt': endedAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
    'pts': [for (final p in points) p.toJson()],
  };

  factory TrackSummary.fromJson(Map<String, dynamic> j) => TrackSummary(
    id: j['id'] as String,
    name: j['name'] as String,
    startedAt: parseTime(j['startedAt']),
    endedAt: parseTime(j['endedAt']),
    updatedAt: parseTime(j['updatedAt']),
    deletedAt: parseTimeOrNull(j['deletedAt']),
    points: [for (final p in (j['pts'] as List? ?? const [])) TimedPoint.fromJson(p as List)],
  );
}

/// Photo metadata shared with the partner (the file itself is fetched separately).
class PhotoMeta {
  const PhotoMeta({
    required this.id,
    required this.takenAt,
    required this.updatedAt,
    this.lat,
    this.lon,
    this.trackId,
    this.caption,
    this.deletedAt,
  });

  final String id;
  final DateTime takenAt;
  final DateTime updatedAt;
  final double? lat, lon;
  final String? trackId;
  final String? caption;
  final DateTime? deletedAt;

  bool get deleted => deletedAt != null;
  bool get hasPosition => lat != null && lon != null;

  factory PhotoMeta.of(Photo p) => PhotoMeta(
    id: p.id,
    takenAt: p.takenAt,
    updatedAt: p.updatedAt,
    lat: p.lat,
    lon: p.lon,
    trackId: p.trackId,
    caption: p.caption,
    deletedAt: p.deletedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'takenAt': takenAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'lat': lat,
    'lon': lon,
    'trackId': trackId,
    'caption': caption,
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
  };

  factory PhotoMeta.fromJson(Map<String, dynamic> j) => PhotoMeta(
    id: j['id'] as String,
    takenAt: parseTime(j['takenAt']),
    updatedAt: parseTime(j['updatedAt']),
    lat: (j['lat'] as num?)?.toDouble(),
    lon: (j['lon'] as num?)?.toDouble(),
    trackId: j['trackId'] as String?,
    caption: j['caption'] as String?,
    deletedAt: parseTimeOrNull(j['deletedAt']),
  );
}

/// Answer of `GET /v1/summaries`.
class Summaries {
  const Summaries({required this.tracks, required this.photos});

  final List<TrackSummary> tracks;
  final List<PhotoMeta> photos;

  Map<String, dynamic> toJson() => {
    'tracks': [for (final t in tracks) t.toJson()],
    'photos': [for (final p in photos) p.toJson()],
  };

  factory Summaries.fromJson(Map<String, dynamic> j) => Summaries(
    tracks: [for (final t in j['tracks'] as List) TrackSummary.fromJson(t as Map<String, dynamic>)],
    photos: [for (final p in j['photos'] as List) PhotoMeta.fromJson(p as Map<String, dynamic>)],
  );
}
