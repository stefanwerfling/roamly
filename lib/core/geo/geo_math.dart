import 'dart:math' as math;

import 'latlng.dart';

class GeoMath {
  const GeoMath._();

  static const earthRadiusM = 6371008.8;

  /// Great-circle distance in metres.
  static double distanceM(double lat1, double lon1, double lat2, double lon2) {
    const r = math.pi / 180;
    final dLat = (lat2 - lat1) * r, dLon = (lon2 - lon1) * r;
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat1 * r) * math.cos(lat2 * r) * math.pow(math.sin(dLon / 2), 2);
    return 2 * earthRadiusM * math.asin(math.min(1, math.sqrt(h)));
  }

  static double distance(LatLng a, LatLng b) => distanceM(a.lat, a.lon, b.lat, b.lon);

  /// Sum of climbs and descents of an elevation profile. GPS altitude is noisy, so changes count only once they
  /// exceed [threshold] metres (hysteresis).
  static ({double ascent, double descent}) climb(Iterable<double?> elevations, {double threshold = 4}) {
    double? ref;
    var up = 0.0, down = 0.0;
    for (final e in elevations) {
      if (e == null) continue;
      if (ref == null) {
        ref = e;
        continue;
      }
      final d = e - ref;
      if (d >= threshold) {
        up += d;
        ref = e;
      } else if (d <= -threshold) {
        down -= d;
        ref = e;
      }
    }
    return (ascent: up, descent: down);
  }

  /// Formats a distance for German UI: "850 m", "4,2 km", "23 km".
  static String formatDistance(double metres) {
    if (metres < 1000) return '${metres.round()} m';
    final km = metres / 1000;
    return km < 10 ? '${km.toStringAsFixed(1).replaceAll('.', ',')} km' : '${km.round()} km';
  }

  static String formatDuration(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')} h';
    return '$m:${s.toString().padLeft(2, '0')} min';
  }

  /// Visit duration in hours → "45 min", "2 h", "1,5 h".
  static String formatHours(double h) {
    if (h < 1) return '${(h * 60).round()} min';
    return h % 1 == 0 ? '${h.toInt()} h' : '${h.toString().replaceAll('.', ',')} h';
  }

  /// Lower-case, without diacritics, ß → ss: for search.
  static String normalize(String s) {
    const map = {'ä': 'a', 'ö': 'o', 'ü': 'u', 'ß': 'ss', 'é': 'e', 'è': 'e', 'á': 'a', 'à': 'a', 'ó': 'o', 'í': 'i'};
    final lower = s.toLowerCase();
    final sb = StringBuffer();
    for (final ch in lower.split('')) {
      sb.write(map[ch] ?? ch);
    }
    return sb.toString();
  }
}
