import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/features/tours/tour.dart';

void main() {
  test('tour JSON: figures, level, Merkliste id, located points', () {
    final t = Tour.fromJson({
      'number': 30,
      'title': 'Trusetaler Wasserfall',
      'distanceKm': 4.1,
      'duration': '1:07',
      'tags': ['natur', 'familie'],
      'parking': {'name': 'Parkplatz', 'address': '98596 Brotterode-Trusetal'},
      'waypoints': [
        {'label': 'A', 'name': 'Parkplatz', 'lat': 50.79, 'lon': 10.41},
        {'label': '1', 'name': 'Wasserfall', 'photo': true, 'lat': 50.795, 'lon': 10.4176},
        {'label': '2', 'name': 'Unbekannt'},
      ],
    });
    expect(t.savedId, 'tour:30');
    expect(t.level, TourLevel.leicht);
    expect(t.distanceText, '4,1 km');
    expect(t.durationText, '1:07 h');
    expect(t.located.map((p) => p.label), ['A', '1']);
    expect(t.points[1].photo, isTrue);
    expect(t.start!.label, 'A');
    expect(Tour.fromJson({'number': 1, 'title': 'x', 'duration': '0:45'}).durationText, '45 min');
    expect(Tour.fromJson({'number': 1, 'title': 'x'}).level, isNull);
  });

  test('bundled tours: valid, unique numbers, every tour has a point in Thüringen', () {
    final list = [
      for (final j in jsonDecode(File('assets/tours/tours.json').readAsStringSync()) as List)
        Tour.fromJson((j as Map).cast()),
    ];
    expect(list.length, greaterThan(30));
    expect(list.map((t) => t.number).toSet().length, list.length);
    for (final t in list) {
      expect(t.located, isNotEmpty, reason: 'tour ${t.number} ${t.title}');
      for (final p in t.located) {
        expect(p.lat, inInclusiveRange(50.2, 51.7), reason: '${t.number} ${p.name}');
        expect(p.lon, inInclusiveRange(9.8, 12.7), reason: '${t.number} ${p.name}');
      }
    }
  });

  test('real ways: decoded inside Thüringen, komoot ways match the card length', () {
    final list = [
      for (final j in jsonDecode(File('assets/tours/tours.json').readAsStringSync()) as List)
        Tour.fromJson((j as Map).cast()),
    ];
    final withWay = list.where((t) => t.path.length > 10).toList();
    expect(withWay.length, greaterThan(20));
    for (final t in withWay) {
      for (final (lat, lon) in t.path) {
        expect(lat, inInclusiveRange(50.2, 51.7));
        expect(lon, inInclusiveRange(9.8, 12.7));
      }
      if (t.pathSource == 'komoot' && t.distanceKm > 0) {
        var m = 0.0;
        for (var i = 1; i < t.path.length; i++) {
          final (a, b) = (t.path[i - 1], t.path[i]);
          final dy = (b.$1 - a.$1) * 111320, dx = (b.$2 - a.$2) * 111320 * 0.633;
          m += math.sqrt(dx * dx + dy * dy);
        }
        expect(m / 1000, closeTo(t.distanceKm, t.distanceKm * 0.05), reason: 'tour ${t.number}');
      }
    }
  });
}
