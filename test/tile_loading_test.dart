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
}
