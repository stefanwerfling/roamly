import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/app/app.dart';
import 'package:roamly/app/providers.dart';
import 'package:roamly/data/models/photo.dart';
import 'package:roamly/data/models/saved_place.dart';
import 'package:roamly/data/models/track.dart';
import 'package:roamly/data/regions/region_repository.dart';
import 'package:roamly/features/tracking/tracking_controller.dart';
import 'package:roamly/services/app_paths.dart';
import 'package:roamly/services/location_service.dart';

class _NoLocation extends LocationService {
  @override
  Future<bool> hasAccess() async => false;
}

class _IdleTracking extends TrackingController {
  @override
  TrackingState build() => const TrackingState();
}

void main() {
  testWidgets('map loads Thüringen; tapping Erfurt opens its card', (tester) async {
    AppPaths.forTest('/tmp');
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    // Decode the real assets outside the fake-async zone (isolates, asset channel).
    final repo = RegionRepository();
    final region = (await tester.runAsync(() async => repo.load((await repo.regions()).first)))!;

    final container = ProviderContainer(overrides: [
      regionProvider.overrideWithValue(AsyncData(region)),
      locationServiceProvider.overrideWithValue(_NoLocation()),
      trackingProvider.overrideWith(_IdleTracking.new),
      savedPlacesProvider.overrideWithValue(const AsyncData(<SavedPlace>[])),
      tracksProvider.overrideWithValue(const AsyncData(<Track>[])),
      photosProvider.overrideWithValue(const AsyncData(<Photo>[])),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const RoamlyApp()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Wanderung starten'), findsOneWidget);

    final camera = container.read(mapControllerProvider);
    expect(camera.size, isNot(Size.zero));
    final at = camera.toScreen(region.placeById['erfurt']!.world);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 400)); // double-tap timeout
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(selectedPlaceIdProvider), 'erfurt');
    expect(find.text('Route planen'), findsOneWidget);
    expect(find.textContaining('Krämerbrücke'), findsOneWidget);

    // fly-to animation finishes
    await tester.pump(const Duration(seconds: 1));
    expect(camera.scale, greaterThan(2));
  });
}
