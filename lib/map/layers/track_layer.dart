import 'package:flutter/rendering.dart';

import '../map_controller.dart';
import '../map_style.dart';
import 'base_layer.dart';

/// A track in world coordinates, split into segments (pauses).
class TrackLine {
  const TrackLine({
    required this.id,
    required this.segments,
    this.live = false,
    this.highlighted = false,
    this.partner = false,
  });

  final String id;
  final List<List<Offset>> segments;
  final bool live;
  final bool highlighted;

  /// Recorded by the partner (drawn in [MapStyle.trackPartner]).
  final bool partner;
}

class TrackLayerPainter extends WorldPainter {
  TrackLayerPainter(super.camera, {required this.tracks, required this.style});

  final List<TrackLine> tracks;
  final MapStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    if (tracks.isEmpty) return;
    withWorld(canvas, size, (s, vp) {
      final u = 1 / s;
      for (final t in tracks) {
        final path = Path();
        for (final seg in t.segments) {
          if (seg.isEmpty) continue;
          path.moveTo(seg.first.dx, seg.first.dy);
          for (final p in seg.skip(1)) {
            path.lineTo(p.dx, p.dy);
          }
        }
        final color = t.live ? style.trackLive : (t.partner ? style.trackPartner : style.track);
        final w = t.live || t.highlighted ? 4.5 : 3.0;
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = (w + 3) * u
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = style.markerRing.withValues(alpha: 0.9),
        );
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = w * u
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = color,
        );
        // start marker
        final first = t.segments.firstWhere((s) => s.isNotEmpty, orElse: () => const []);
        if (first.isNotEmpty) {
          canvas.drawCircle(first.first, 6 * u, Paint()..color = style.markerRing);
          canvas.drawCircle(first.first, 4 * u, Paint()..color = const Color(0xff3f8f4f));
        }
      }
    });
  }

  @override
  bool shouldRepaint(TrackLayerPainter old) => old.tracks != tracks || old.style != style;
}

/// Own position: dot, accuracy circle, heading wedge.
class LocationLayerPainter extends CustomPainter {
  LocationLayerPainter({required this.camera, required this.style, this.world, this.accuracyWorld = 0, this.heading})
    : super(repaint: camera);

  final MapController camera;
  final MapStyle style;
  final Offset? world;

  /// Accuracy radius in world units.
  final double accuracyWorld;
  final double? heading;

  @override
  void paint(Canvas canvas, Size size) {
    final w = world;
    if (w == null) return;
    final p = camera.toScreen(w);
    final acc = accuracyWorld * camera.scale;
    if (acc > 10) {
      canvas.drawCircle(p, acc, Paint()..color = style.location.withValues(alpha: 0.12));
      canvas.drawCircle(
        p,
        acc,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = style.location.withValues(alpha: 0.35),
      );
    }
    final h = heading;
    if (h != null && h >= 0) {
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(h * 3.141592653589793 / 180);
      final wedge = Path()
        ..moveTo(0, -22)
        ..lineTo(-9, -6)
        ..lineTo(9, -6)
        ..close();
      canvas.drawPath(wedge, Paint()..color = style.location.withValues(alpha: 0.45));
      canvas.restore();
    }
    canvas.drawCircle(p, 10, Paint()..color = const Color(0x33000000));
    canvas.drawCircle(p, 9, Paint()..color = const Color(0xffffffff));
    canvas.drawCircle(p, 6.5, Paint()..color = style.location);
  }

  @override
  bool shouldRepaint(LocationLayerPainter old) =>
      old.world != world || old.accuracyWorld != accuracyWorld || old.heading != heading || old.style != style;
}
