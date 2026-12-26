import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/regions/region_models.dart';
import '../../map/map_controller.dart';
import 'tour.dart';

const tourRed = Color(0xffd2452f);
const tourPhotoBlue = Color(0xff23306b);

/// Draws a tour's numbered points on the map (A = start, red = stop, dark blue = photo spot), joined in order by a
/// dashed line. The real path is not known, so the line only shows the order of the points.
class TourOverlay extends StatelessWidget {
  const TourOverlay({super.key, required this.tour, required this.region, required this.controller});

  final Tour tour;
  final RegionData region;
  final MapController controller;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(
      size: Size.infinite,
      painter: _TourPainter(
        [for (final p in tour.located) (p, region.projection.project(p.lat!, p.lon!))],
        tour.loop,
        controller,
        [for (final (lat, lon) in tour.path) region.projection.project(lat, lon)],
      ),
    ),
  );
}

class _TourPainter extends CustomPainter {
  _TourPainter(this.points, this.loop, this.c, this.way) : super(repaint: c);

  final List<(TourPoint, Offset)> points;

  /// The real way (world units); when known it is drawn instead of the dashed point-to-point line.
  final List<Offset> way;
  final bool loop;
  final MapController c;

  @override
  void paint(Canvas canvas, Size size) {
    if (way.length > 1) _drawWay(canvas);
    if (points.isEmpty) return;
    final screen = [for (final (_, w) in points) c.toScreen(w)];
    final path = [...screen, if (loop && screen.length > 2) screen.first];
    final halo = Paint()
      ..color = Colors.white.withValues(alpha: 0.85)
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    final dash = Paint()
      ..color = tourRed
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final view = (Offset.zero & size).inflate(20);
    for (var i = 0; way.length < 2 && i + 1 < path.length; i++) {
      final seg = _clip(path[i], path[i + 1], view);
      if (seg == null) continue;
      _dashed(canvas, seg.$1, seg.$2, halo, 9, 7);
      _dashed(canvas, seg.$1, seg.$2, dash, 9, 7);
    }
    // later points first, so A stays on top when points overlap
    for (var i = points.length - 1; i >= 0; i--) {
      final (p, _) = points[i];
      final o = screen[i];
      const r = 13.0;
      canvas.drawCircle(o + const Offset(0, 1.5), r + 2, Paint()..color = const Color(0x55000000));
      canvas.drawCircle(o, r + 2, Paint()..color = Colors.white);
      canvas.drawCircle(o, r, Paint()..color = p.photo ? tourPhotoBlue : tourRed);
      final tp = TextPainter(
        text: TextSpan(
          text: p.label,
          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, o - Offset(tp.width / 2, tp.height / 2));
    }
  }

  /// Solid line along the way, in world units under the camera transform (a few hundred points: cheap).
  void _drawWay(Canvas canvas) {
    final s = c.scale;
    final p = Path()..moveTo(way.first.dx, way.first.dy);
    for (final o in way.skip(1)) {
      p.lineTo(o.dx, o.dy);
    }
    canvas.save();
    canvas.translate(c.size.width / 2, c.size.height / 2);
    canvas.scale(s);
    canvas.translate(-c.center.dx, -c.center.dy);
    Paint line(Color color, double px) => Paint()
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = px / s
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(p, line(Colors.white.withValues(alpha: 0.9), 8));
    canvas.drawPath(p, line(tourRed, 4.5));
    canvas.restore();
  }

  /// The part of a–b inside [r] (Liang–Barsky), or null. Keeps the dash loop short however far one zooms in.
  static (Offset, Offset)? _clip(Offset a, Offset b, Rect r) {
    if (!a.dx.isFinite || !a.dy.isFinite || !b.dx.isFinite || !b.dy.isFinite) return null;
    var t0 = 0.0, t1 = 1.0;
    final dx = b.dx - a.dx, dy = b.dy - a.dy;
    for (final (p, q) in [(-dx, a.dx - r.left), (dx, r.right - a.dx), (-dy, a.dy - r.top), (dy, r.bottom - a.dy)]) {
      if (p == 0) {
        if (q < 0) return null;
        continue;
      }
      final t = q / p;
      if (p < 0) {
        if (t > t1) return null;
        if (t > t0) t0 = t;
      } else {
        if (t < t0) return null;
        if (t < t1) t1 = t;
      }
    }
    return (a + Offset(dx, dy) * t0, a + Offset(dx, dy) * t1);
  }

  void _dashed(Canvas canvas, Offset a, Offset b, Paint paint, double on, double off) {
    final d = b - a;
    final len = d.distance;
    if (len < 1) return;
    final dir = d / len;
    for (var s = 0.0; s < len; s += on + off) {
      canvas.drawLine(a + dir * s, a + dir * math.min(s + on, len), paint);
    }
  }

  @override
  bool shouldRepaint(_TourPainter old) => old.points != points || old.loop != loop || old.way != way;
}

/// World rectangle around all located points of [tour] (for fitting the map).
Rect? tourBounds(Tour tour, RegionData region) {
  Rect? r;
  for (final (lat, lon) in [for (final p in tour.located) (p.lat!, p.lon!), ...tour.path]) {
    final w = region.projection.project(lat, lon);
    final pr = Rect.fromCenter(center: w, width: 0, height: 0);
    r = r == null ? pr : r.expandToInclude(pr);
  }
  return r;
}
