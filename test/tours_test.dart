import 'dart:convert';
import 'dart:io';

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
}
