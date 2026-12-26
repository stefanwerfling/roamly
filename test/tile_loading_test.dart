import 'package:flutter/foundation.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/data/regions/region_models.dart';
import 'package:roamly/data/regions/region_repository.dart';
import 'package:roamly/map/map_controller.dart';
import 'package:roamly/map/roamly_map.dart';

void main() {
  testWidgets('zoomed in on Tonndorf the map asks for the detail tiles around it, not at overview zoom', (
    tester,
  ) async {
    final repo = RegionRepository();
    final region = (await tester.runAsync(() async => repo.load((await repo.regions()).first)))!;
    final requested = <String>[];
    final controller = MapController();

    await tester.pumpWidget(
      MaterialApp(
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
      ),
    );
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

  testWidgets('track detail: fit queued before the map has a size still loads the tiles under the hike', (
    tester,
  ) async {
    final repo = RegionRepository();
    final region = (await tester.runAsync(() async => repo.load((await repo.regions()).first)))!;
    final requested = <String>[];
    final controller = MapController();
    // like TrackDetailScreen: fit is called in build, before the map is laid out
    final tonndorf = region.projection.project(50.89426, 11.21049);
    controller.fit(Rect.fromCenter(center: tonndorf, width: 4, height: 3), maxScale: 60, animate: false);

    await tester.pumpWidget(
      MaterialApp(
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
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(controller.scale, lessThanOrEqualTo(60), reason: 'maxScale applies to a queued fit too');
    expect(requested, contains('112_508'));
  });

  testWidgets('track detail: a map rebuilt after scrolling back up loads its detail tiles again', (tester) async {
    final repo = RegionRepository();
    final region = (await tester.runAsync(() async => repo.load((await repo.regions()).first)))!;
    final requested = <String>[];
    final controller = MapController();
    final tonndorf = region.projection.project(50.89426, 11.21049);
    controller.fit(Rect.fromCenter(center: tonndorf, width: 4, height: 3), maxScale: 60, animate: false);
    Widget map(bool shown) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 400,
          height: 320,
          child: shown
              ? RoamlyMap(
                  region: region,
                  controller: controller,
                  places: const [],
                  loadPlan: (_) => Completer<TownPlan>().future,
                  loadTile: (key) {
                    requested.add(key);
                    return Completer<TownPlan>().future;
                  },
                )
              : const SizedBox(),
        ),
      ),
    );
    await tester.pumpWidget(map(true));
    await tester.pump();
    expect(requested, contains('112_508'));
    // scrolled away (the ListView disposes the map) and back: same controller, same size, nothing moved
    await tester.pumpWidget(map(false));
    requested.clear();
    await tester.pumpWidget(map(true));
    await tester.pump();
    expect(requested, contains('112_508'), reason: 'the new map must ask for the tiles in view itself');
  });

  testWidgets('after the tiles in view the neighbouring tiles are preloaded for panning', (tester) async {
    final repo = RegionRepository();
    final region = (await tester.runAsync(() async => repo.load((await repo.regions()).first)))!;
    final requested = <String>[];
    final controller = MapController();
    final tonndorf = region.projection.project(50.89426, 11.21049);
    controller.fit(Rect.fromCenter(center: tonndorf, width: 4, height: 3), maxScale: 60, animate: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 400,
            height: 320,
            child: RoamlyMap(
              region: region,
              controller: controller,
              places: const [],
              loadPlan: (_) => Completer<TownPlan>().future,
              loadTile: (key) async {
                requested.add(key);
                return TownPlan(id: key, name: key, layers: const {}, bounds: Rect.zero);
              },
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(requested.first, '112_508', reason: 'the tile in view first');
    expect(requested, containsAll(['112_509', '111_508', '113_508', '112_507']), reason: 'then its neighbours');
    expect(requested.toSet().length, requested.length, reason: 'each tile once');
  });

  testWidgets('landscape view with old tiles cached: loading settles instead of reloading forever', (tester) async {
    final repo = RegionRepository();
    final region = (await tester.runAsync(() async => repo.load((await repo.regions()).first)))!;
    final requested = <String>[];
    final controller = MapController();
    final tonndorf = region.projection.project(50.89426, 11.21049);
    // S23 in landscape (logical pixels, map area under the status bar and above the navigation bar)
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 840,
            height: 300,
            child: RoamlyMap(
              region: region,
              controller: controller,
              places: const [],
              loadPlan: (_) => Completer<TownPlan>().future,
              loadTile: (key) {
                requested.add(key);
                return SynchronousFuture(TownPlan(id: key, name: key, layers: const {}, bounds: Rect.zero));
              },
            ),
          ),
        ),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 5));
      }
    }

    // pan around at several zoom levels, so the cache holds tiles of earlier views
    for (final scale in [4.0, 5.0, 6.0, 7.0, 8.0, 10.0, 12.0]) {
      for (final d in [
        Offset.zero,
        const Offset(60, 0),
        const Offset(60, 40),
        const Offset(-50, 30),
        const Offset(0, -45),
        Offset.zero,
      ]) {
        controller.jumpTo(center: tonndorf + d, scale: scale);
        await settle();
        final before = requested.length;
        await settle();
        expect(requested.length, before, reason: 'scale $scale offset $d: no tile is loaded again and again');
      }
    }
  });
}
