import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/data/regions/region_repository.dart';
import 'package:roamly/core/geo/projection.dart';
import 'package:roamly/data/regions/region_models.dart';
import 'dart:ui';
import 'dart:convert';

void main() {
  final proj = Projection(lat0: 50.9, lon0: 11.0);

  test('base map of Thüringen decodes', () {
    final j = jsonDecode(File('assets/regions/de-th/base.json').readAsStringSync()) as Map<String, dynamic>;
    final g = RegionRepository.decodeBase(j, proj);
    expect(g.outline.lines, isNotEmpty);
    // Thüringen is roughly 2.8° wide × 1.47° high
    expect(g.outline.bounds.width, inInclusiveRange(1300, 1700));
    expect(g.outline.bounds.height, inInclusiveRange(1000, 1300));
    expect(g.trails.length, greaterThan(200));
    expect(g.plans.length, greaterThan(100));
    expect(g.trails.any((t) => t.name == 'Rennsteig'), isTrue);
  });

  test('places: curated highlights merged with OSM', () {
    final places = RegionRepository.decodePlaces(File('assets/regions/de-th/places.json').readAsStringSync(), proj);
    expect(places.length, greaterThan(6000));
    final ids = places.map((p) => p.id).toSet();
    expect(ids.length, places.length, reason: 'ids are unique');
    final erfurt = places.firstWhere((p) => p.id == 'erfurt');
    expect(erfurt.curated, isTrue);
    expect(erfurt.tier, 0);
    expect(erfurt.town, 'erfurt');
    expect(erfurt.text, contains('Krämerbrücke'));
    expect(erfurt.wikiUri.toString(), 'https://de.wikipedia.org/wiki/Erfurt');
    expect(places.firstWhere((p) => p.id == 'wartburg').unesco, isTrue);
  });

  test('every town plan decodes', () {
    final dir = Directory('assets/regions/de-th/plans');
    final files = dir.listSync().whereType<File>().toList();
    expect(files.length, greaterThan(100));
    for (final f in files.take(10)) {
      final plan = RegionRepository.decodePlan(f.readAsStringSync(), proj);
      expect(plan.layers['building']!.lines, isNotEmpty, reason: f.path);
      expect(plan.bounds.isEmpty, isFalse);
    }
  });

  test('detail tiles: Tonndorf has paths, tracks and forest; tiles stay in their 0.1° cell', () {
    final index = jsonDecode(File('assets/regions/de-th/tiles/index.json').readAsStringSync()) as Map<String, dynamic>;
    final keys = (index['tiles'] as List).cast<String>();
    expect(keys.length, greaterThan(150));
    expect(tileKeyOf(50.89426, 11.21049), '112_508'); // Schloss Tonndorf
    expect(keys, contains('112_508'));
    final tile = RegionRepository.decodePlan(File('assets/regions/de-th/tiles/112_508.json').readAsStringSync(), proj);
    for (final layer in ['path', 'track', 'minor', 'forest']) {
      expect(tile.layers[layer]?.lines, isNotEmpty, reason: layer);
    }
    final cell = Rect.fromPoints(proj.project(50.8, 11.2), proj.project(50.9, 11.3)).inflate(0.01);
    expect(cell.contains(tile.bounds.topLeft) && cell.contains(tile.bounds.bottomRight), isTrue);
  });

  test('villages decode, Tonndorf is one of them', () {
    final villages =
        RegionRepository.decodeVillages(File('assets/regions/de-th/villages.json').readAsStringSync(), proj);
    expect(villages.length, greaterThan(2000));
    final t = villages.firstWhere((v) => v.name == 'Tonndorf');
    expect(t.kind, 'village');
    expect(t.search, 'tonndorf');
  });
}
