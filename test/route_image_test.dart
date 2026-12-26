import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/data/models/photo.dart';
import 'package:roamly/data/models/track.dart';
import 'package:roamly/features/tracking/hike_person.dart';
import 'package:roamly/features/tracking/route_image.dart';

void main() {
  testWidgets('the shared picture contains the whole card: map area plus the per-person blocks', (tester) async {
    final t0 = DateTime(2026, 12, 26, 15);
    final pts = [
      for (var i = 0; i < 30; i++)
        TrackPoint(
          lat: 50.89 + i * 0.0003,
          lon: 11.21,
          time: t0.add(Duration(minutes: i)),
          ele: 390.0 + i,
        ),
    ];
    final track = Track(
      id: 't',
      name: 'Schloss Tonndorf',
      startedAt: t0,
      createdAt: t0,
      updatedAt: t0,
      distanceM: 1000,
      movingS: 1800,
      steps: 1400,
    );
    final photo = Photo(
      id: 'p',
      path: 'p.jpg',
      thumbPath: 'p_t.jpg',
      takenAt: t0.add(const Duration(minutes: 10)),
      createdAt: t0,
      updatedAt: t0,
    );
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 400,
                child: Column(
                  children: [
                    const SizedBox(height: 400, child: ColoredBox(color: Color(0xffc4dbb0))),
                    HikePersonSection(
                      track: track,
                      points: pts,
                      name: 'Ich',
                      color: const Color(0xff7656b8),
                      photos: [photo],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('1.400'), findsOneWidget, reason: 'counted steps, no ≈');
    expect(find.text('Schritte'), findsOneWidget);
    final dir = Directory.systemTemp.createTempSync('roamly_img');
    await tester.runAsync(() async {
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final out = await captureToPng(boundary, File('${dir.path}/w.png'));
      final img = (await (await ui.instantiateImageCodec(await out.readAsBytes())).getNextFrame()).image;
      expect(img.width, 1080);
      expect(img.height, greaterThan(1080 + 300), reason: 'blocks below the map are part of the picture');
    });
    dir.deleteSync(recursive: true);
  });

  test('a photo is placed where the walker was at that time', () {
    final t0 = DateTime(2026, 12, 26, 15);
    final s = ElevationSeries.of([
      for (var i = 0; i < 11; i++)
        TrackPoint(
          lat: 50.89 + i * 0.0009,
          lon: 11.21,
          time: t0.add(Duration(minutes: i)),
          ele: 400,
        ),
    ]);
    expect(s.distanceAt(t0.add(const Duration(minutes: 5)))!, closeTo(500, 10));
    expect(s.distanceAt(t0.subtract(const Duration(hours: 1))), isNull, reason: 'before the hike');
  });
}
