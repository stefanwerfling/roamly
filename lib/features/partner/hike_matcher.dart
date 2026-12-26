import '../../core/geo/geo_math.dart';
import 'sync_models.dart';

/// A hike both did together, as recognised from the two phones' data.
class HikeMatch {
  const HikeMatch({required this.mine, required this.theirs, required this.photos, required this.score});

  /// My track.
  final TrackSummary mine;

  /// The partner's track of the same hike; null when the partner only took photos.
  final TrackSummary? theirs;

  /// The partner's photos belonging to the hike.
  final List<PhotoMeta> photos;

  /// Share of samples where both were close together (1 for photo-only matches).
  final double score;

  /// Same value on both phones: the smaller of the two track ids.
  String get hikeId {
    final t = theirs;
    if (t == null) return mine.id;
    return mine.id.compareTo(t.id) < 0 ? mine.id : t.id;
  }

  /// Key of the user's decision about this match.
  String key(String contactId) => '$contactId|${mine.id}|${theirs?.id ?? 'photos'}';
}

/// Recognises shared hikes from track summaries and photo metadata. Pure and deterministic: both phones get the
/// same result from the same data.
class HikeMatcher {
  const HikeMatcher({
    this.minOverlap = const Duration(minutes: 10),
    this.step = const Duration(seconds: 30),
    this.maxGap = const Duration(minutes: 5),
    this.nearM = 75,
    this.minShare = 0.6,
    this.minSamples = 5,
    this.photoNearM = 100,
    this.photoSlack = const Duration(minutes: 5),
  });

  /// The two recordings must overlap in time at least this long.
  final Duration minOverlap;

  /// Sampling interval over the overlap.
  final Duration step;

  /// A track has no position at a time if its nearest fixes are further apart than this.
  final Duration maxGap;

  /// Two positions at the same time closer than this count as "together".
  final double nearM;

  /// Share of "together" samples needed.
  final double minShare;
  final int minSamples;

  /// A partner photo belongs to my hike if taken during it and at most this far from my line (or without position).
  final double photoNearM;
  final Duration photoSlack;

  List<HikeMatch> find({
    required List<TrackSummary> mine,
    required List<TrackSummary> theirs,
    required List<PhotoMeta> theirPhotos,
  }) {
    final mineLive = mine.where((t) => !t.deleted && t.points.length >= 2).toList();
    final theirsLive = theirs.where((t) => !t.deleted && t.points.length >= 2).toList();
    final photos = theirPhotos.where((p) => !p.deleted).toList();
    final usedTheirs = <String>{};
    final usedPhotos = <String>{};
    final out = <HikeMatch>[];

    for (final m in mineLive) {
      TrackSummary? best;
      var bestScore = 0.0;
      for (final t in theirsLive) {
        if (usedTheirs.contains(t.id)) continue;
        final s = together(m, t);
        if (s != null && s > bestScore) {
          best = t;
          bestScore = s;
        }
      }
      if (best != null) usedTheirs.add(best.id);
      final ph = <PhotoMeta>[
        for (final p in photos)
          if (!usedPhotos.contains(p.id) &&
              ((best != null && p.trackId == best.id) || (_orphan(p, theirsLive, usedTheirs) && _during(p, m))))
            p,
      ];
      usedPhotos.addAll(ph.map((p) => p.id));
      if (best != null || ph.isNotEmpty) {
        out.add(HikeMatch(mine: m, theirs: best, photos: ph, score: best == null ? 1 : bestScore));
      }
    }
    return out;
  }

  /// A photo not attached to one of the partner's (other) recorded tracks.
  bool _orphan(PhotoMeta p, List<TrackSummary> theirs, Set<String> used) =>
      p.trackId == null || theirs.every((t) => t.id != p.trackId) || !used.contains(p.trackId);

  bool _during(PhotoMeta p, TrackSummary m) {
    if (p.takenAt.isBefore(m.startedAt.subtract(photoSlack)) || p.takenAt.isAfter(m.endedAt.add(photoSlack))) {
      return false;
    }
    if (!p.hasPosition) return true;
    for (final q in m.points) {
      if (GeoMath.distanceM(p.lat!, p.lon!, q.lat, q.lon) <= photoNearM) return true;
    }
    return false;
  }

  /// Share of the common time both were within [nearM], or null when they were not on the same hike.
  double? together(TrackSummary a, TrackSummary b) {
    final from = a.startedAt.isAfter(b.startedAt) ? a.startedAt : b.startedAt;
    final to = a.endedAt.isBefore(b.endedAt) ? a.endedAt : b.endedAt;
    if (to.difference(from) < minOverlap) return null;
    var valid = 0, near = 0;
    for (var t = from; !t.isAfter(to); t = t.add(step)) {
      final pa = _at(a.points, t), pb = _at(b.points, t);
      if (pa == null || pb == null) continue;
      valid++;
      if (GeoMath.distanceM(pa.$1, pa.$2, pb.$1, pb.$2) <= nearM) near++;
    }
    if (valid < minSamples) return null;
    final share = near / valid;
    return share >= minShare ? share : null;
  }

  /// Position at [t], linearly interpolated; null outside the track or inside a gap.
  (double, double)? _at(List<TimedPoint> pts, DateTime t) {
    if (pts.isEmpty || t.isBefore(pts.first.time) || t.isAfter(pts.last.time)) return null;
    var lo = 0, hi = pts.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (pts[mid].time.isAfter(t)) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    final a = pts[lo], b = pts[hi];
    final span = b.time.difference(a.time);
    if (span > maxGap) return null;
    if (span == Duration.zero) return (a.lat, a.lon);
    final f = t.difference(a.time).inMilliseconds / span.inMilliseconds;
    return (a.lat + (b.lat - a.lat) * f, a.lon + (b.lon - a.lon) * f);
  }
}
