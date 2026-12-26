import 'package:flutter/material.dart';
import 'package:path_drawing/path_drawing.dart';

import '../../data/regions/region_models.dart';

/// Round category badge with the stroked SVG icon (same as on the map).
class CategoryIcon extends StatelessWidget {
  const CategoryIcon(this.category, {super.key, this.size = 28, this.dimmed = false});

  final PlaceCategory? category;
  final double size;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final c = category;
    final color = c?.color ?? Colors.grey;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: dimmed ? Colors.grey.withValues(alpha: 0.4) : color, shape: BoxShape.circle),
      child: c == null ? null : CustomPaint(painter: _IconPainter(c.icon)),
    );
  }
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.svg);

  final String svg;
  static final _cache = <String, Path>{};

  @override
  void paint(Canvas canvas, Size size) {
    final path = _cache.putIfAbsent(svg, () => parseSvgPathData(svg));
    final k = size.width * 0.6 / 24;
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(k);
    canvas.translate(-12, -12);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_IconPainter old) => old.svg != svg;
}
