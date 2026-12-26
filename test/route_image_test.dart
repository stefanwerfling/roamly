import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/features/tracking/route_image.dart';

void main() {
  testWidgets('the shared hike picture has the map on top and the card with figures below', (tester) async {
    final dir = Directory.systemTemp.createTempSync('roamly_img');
    final out = File('${dir.path}/w.png');
    await tester.runAsync(() async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 1200, 900), Paint()..color = const Color(0xffc4dbb0));
      final map = await rec.endRecording().toImage(1200, 900);
      await buildRouteImage(
        map: map,
        title: 'Wanderung: Schloss Tonndorf',
        subtitle: '26.12.2026, 15:22 · Schloss Tonndorf',
        legend: const [
          (color: Color(0xff7656b8), text: 'Ich · 1,2 km'),
          (color: Color(0xff1f8a86), text: 'Anna · 346 m'),
        ],
        stats: const [(value: '1,2 km', label: 'Strecke'), (value: '43:28', label: 'Zeit')],
        out: out,
      );
      final img = await (await ui.instantiateImageCodec(await out.readAsBytes())).getNextFrame();
      expect(img.image.width, 1200);
      expect(img.image.height, greaterThan(900 + 200), reason: 'card below the map');
    });
    dir.deleteSync(recursive: true);
  });
}
