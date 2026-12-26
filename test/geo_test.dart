import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/core/geo/geo_math.dart';
import 'package:roamly/core/geo/polyline.dart';
import 'package:roamly/core/geo/projection.dart';
import 'package:roamly/data/models/track.dart';
import 'package:roamly/features/tracking/track_stats.dart';

void main() {
  group('Polyline', () {
    test('decodes like jsNGraph (fixture from tool/import_jsngraph.mjs)', () {
      final samples = jsonDecode(File('test/fixtures/polyline.json').readAsStringSync()) as List;
      expect(samples, isNotEmpty);
      for (final s in samples) {
        final d = Polyline.decodeLonLat(s['s'] as String, (s['unit'] as num).toDouble());
        final expected = s['latlon'] as List;
        expect(d.length, expected.length * 2);
        for (var i = 0; i < expected.length; i++) {
          expect(d[i * 2 + 1], closeTo((expected[i][0] as num).toDouble(), 1e-9));
          expect(d[i * 2], closeTo((expected[i][1] as num).toDouble(), 1e-9));
        }
      }
    });

    test('encode → decode round trip', () {
      const pts = [(50.9787, 11.0328), (50.9795, 11.3235), (50.6487, 11.3664)];
      final d = Polyline.decodeLonLat(Polyline.encode(pts, 1e5), 1e5);
      for (var i = 0; i < pts.length; i++) {
        expect(d[i * 2 + 1], closeTo(pts[i].$1, 1e-5));
        expect(d[i * 2], closeTo(pts[i].$2, 1e-5));
      }
    });
  });

  test('projection round trip and scale', () {
    final p = Projection(lat0: 50.9, lon0: 11.0);
    final w = p.project(50.9787, 11.0328);
    final back = p.unproject(w);
    expect(back.lat, closeTo(50.9787, 1e-9));
    expect(back.lon, closeTo(11.0328, 1e-9));
    // 1 km north ≈ 7.24 world units
    final n = p.project(50.9 + 1000 / 110540, 11.0);
    expect(-n.dy, closeTo(1000 * p.unitsPerMetre, 1e-6));
  });

  test('distance Erfurt – Weimar ≈ 20 km', () {
    final d = GeoMath.distanceM(50.9787, 11.0328, 50.9795, 11.3235);
    expect(d, closeTo(20380, 150));
  });

  test('climb uses hysteresis against GPS noise', () {
    final r = GeoMath.climb([300, 301, 299, 302, 310, 309, 320, 315, 300]);
    expect(r.ascent, closeTo(20, 0.01));
    expect(r.descent, closeTo(20, 0.01));
  });

  test('track stats: no distance across pause segments, jitter ignored', () {
    final t0 = DateTime(2026, 5, 1, 10);
    TrackPoint pt(double lat, double lon, int seg, int s, [double? ele]) =>
        TrackPoint(lat: lat, lon: lon, time: t0.add(Duration(seconds: s)), segment: seg, ele: ele);
    final s = TrackStats();
    expect(s.add(pt(50.0, 11.0, 0, 0, 300)), isTrue);
    expect(s.add(pt(50.00001, 11.0, 0, 5, 300)), isFalse); // ~1 m jitter
    expect(s.add(pt(50.001, 11.0, 0, 30, 310)), isTrue); // ~111 m
    expect(s.add(pt(50.01, 11.0, 1, 600, 330)), isTrue); // new segment: not counted
    expect(s.add(pt(50.011, 11.0, 1, 630, 335)), isTrue);
    expect(s.distanceM, closeTo(222.4, 1));
    expect(s.ascentM, closeTo(35, 0.01));
  });

  test('formatting', () {
    expect(GeoMath.formatDistance(850), '850 m');
    expect(GeoMath.formatDistance(4230), '4,2 km');
    expect(GeoMath.formatHours(0.5), '30 min');
    expect(GeoMath.formatHours(1.5), '1,5 h');
    expect(GeoMath.formatDuration(const Duration(minutes: 75, seconds: 3)), '1:15:03 h');
  });
}
