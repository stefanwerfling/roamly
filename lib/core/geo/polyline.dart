import 'dart:typed_data';

/// Decoder for the polyline strings of the region assets (see `tool/import_jsngraph.mjs`): zig-zag deltas in 5-bit
/// chunks + 63, longitude before latitude, integer coordinates in `1 / unit` degrees.
class Polyline {
  const Polyline._();

  /// Decodes to interleaved `[lon0, lat0, lon1, lat1, …]` in degrees.
  static Float64List decodeLonLat(String s, double unit) {
    final out = <double>[];
    var i = 0, x = 0, y = 0;
    final n = s.length;
    int read() {
      var result = 0, shift = 0, b = 0;
      do {
        b = s.codeUnitAt(i++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20 && i < n);
      return (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    }

    while (i < n) {
      x += read();
      if (i >= n) break;
      y += read();
      out
        ..add(x / unit)
        ..add(y / unit);
    }
    return Float64List.fromList(out);
  }

  /// Encodes `[lat, lon]` pairs (the inverse of [decodeLonLat]).
  static String encode(Iterable<(double lat, double lon)> points, double unit) {
    final sb = StringBuffer();
    var px = 0, py = 0;
    void put(int v) {
      v = v < 0 ? ~(v << 1) : v << 1;
      while (v >= 0x20) {
        sb.writeCharCode((0x20 | (v & 0x1f)) + 63);
        v >>= 5;
      }
      sb.writeCharCode(v + 63);
    }

    for (final (lat, lon) in points) {
      final x = (lon * unit).round(), y = (lat * unit).round();
      put(x - px);
      put(y - py);
      px = x;
      py = y;
    }
    return sb.toString();
  }
}
