import '../../core/geo/geo_math.dart';
import '../../data/models/track.dart';

/// Incremental statistics of a recording (distance within segments, climb with hysteresis).
class TrackStats {
  TrackStats();

  double distanceM = 0;
  double ascentM = 0;
  double descentM = 0;
  TrackPoint? _last;
  double? _eleRef;

  static const climbThreshold = 4.0;

  /// Adds a point; returns false if it is too close to the previous one to count (GPS jitter).
  bool add(TrackPoint p, {double minStepM = 3}) {
    final last = _last;
    if (last != null && last.segment == p.segment) {
      final d = GeoMath.distanceM(last.lat, last.lon, p.lat, p.lon);
      if (d < minStepM) return false;
      distanceM += d;
    }
    _last = p;
    final e = p.ele;
    if (e != null) {
      final ref = _eleRef;
      if (ref == null) {
        _eleRef = e;
      } else if (e - ref >= climbThreshold) {
        ascentM += e - ref;
        _eleRef = e;
      } else if (ref - e >= climbThreshold) {
        descentM += ref - e;
        _eleRef = e;
      }
    }
    return true;
  }

  static TrackStats of(Iterable<TrackPoint> points) {
    final s = TrackStats();
    for (final p in points) {
      s.add(p, minStepM: 0);
    }
    return s;
  }
}
