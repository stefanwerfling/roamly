import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'latlng.dart';

/// Equirectangular projection around a region centre, as used by jsNGraph: one world unit = 1 / [k] degree of
/// latitude (≈ 138 m for k = 800). Accurate enough for a federal state; each region brings its own centre.
class Projection {
  Projection({required this.lat0, required this.lon0, this.k = 800}) : cosLat0 = math.cos(lat0 * math.pi / 180);

  final double lat0;
  final double lon0;
  final double k;
  final double cosLat0;

  /// World units per metre (north–south).
  double get unitsPerMetre => k / 110540;

  Offset project(double lat, double lon) => Offset((lon - lon0) * cosLat0 * k, -(lat - lat0) * k);

  Offset projectLatLng(LatLng p) => project(p.lat, p.lon);

  LatLng unproject(Offset w) => LatLng(lat0 - w.dy / k, lon0 + w.dx / (cosLat0 * k));

  /// Projects interleaved `[lon, lat, …]` degrees (from `Polyline.decodeLonLat`) into interleaved world `[x, y, …]`.
  Float32List projectLonLat(Float64List lonLat) {
    final out = Float32List(lonLat.length);
    final kx = cosLat0 * k;
    for (var i = 0; i < lonLat.length; i += 2) {
      out[i] = (lonLat[i] - lon0) * kx;
      out[i + 1] = -(lonLat[i + 1] - lat0) * k;
    }
    return out;
  }
}
