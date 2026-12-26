import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/data/regions/region_models.dart';
import 'package:roamly/data/regions/region_repository.dart';
import 'package:roamly/map/map_controller.dart';
import 'package:roamly/map/roamly_map.dart';

void main() {
  testWidgets('zoomed in on Tonndorf the map asks for the detail tiles around it, not at overview zoom', (tester) async {
    final repo = RegionRepository();
    final region = (await tester.runAsync(() async => repo.load((await repo.regions()).first)))!;
    final requested = <String>[];
    final controller = MapController();

    await tester.pumpWidget(MaterialApp(
      home: RoamlyMap(
        region: region,
        controller: controller,
        places: const [],
        loadPlan: (_) => Completer<TownPlan>().future,
        loadTile: (key) {
          requested.add(key);
          return Completer<TownPlan>().future; // never completes: only the requests matter here
        },
      ),
    ));
    await tester.pump();

    // overview of Thüringen: no detail tiles
    controller.fit(region.geometry.outline.bounds, animate: false);
    await tester.pump();
    expect(requested, isEmpty);

    // ~3 km around Schloss Tonndorf
    final tonndorf = region.projection.project(50.89426, 11.21049);
    controller.fit(Rect.fromCenter(center: tonndorf, width: 20, height: 20), animate: false);
    await tester.pump();
    expect(requested, isNotEmpty);
    expect(requested.first, '112_508', reason: 'the tile under the view centre loads first');
    expect(requested.length, lessThanOrEqualTo(3), reason: 'at most 3 tiles load at once');
  });

  testWidgets('track detail: fit queued before the map has a size still loads the tiles under the hike', (tester) async {
    final repo = RegionRepository();
    final region = (await tester.runAsync(() async => repo.load((await repo.regions()).first)))!;
    final requested = <String>[];
    final controller = MapController();
    // like TrackDetailScreen: fit is called in build, before the map is laid out
    final tonndorf = region.projection.project(50.89426, 11.21049);
    controller.fit(Rect.fromCenter(center: tonndorf, width: 4, height: 3), maxScale: 60, animate: false);

    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 400,
          height: 320,
          child: RoamlyMap(
            region: region,
            controller: controller,
            places: const [],
            loadPlan: (_) => Completer<TownPlan>().future,
            loadTile: (key) {
              requested.add(key);
              return Completer<TownPlan>().future;
            },
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    expect(controller.scale, lessThanOrEqualTo(60), reason: 'maxScale applies to a queued fit too');
    expect(requested, contains('112_508'));
  });
}
