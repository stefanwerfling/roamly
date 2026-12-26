import 'dart:typed_data';
import 'dart:ui';

import '../data/regions/region_models.dart';

/// A [Shape] split into grid cells of `Path`s, so only cells in the viewport get drawn.
class TiledPath {
  TiledPath(Shape shape, {this.cell = 60, bool close = false}) {
    final paths = <int, Path>{};
    final bounds = <int, Rect>{};
    for (final line in shape.lines) {
      if (line.length < 4) continue;
      final b = _bounds(line);
      final key = _key(b.center);
      final path = paths.putIfAbsent(key, Path.new);
      path.moveTo(line[0], line[1]);
      for (var i = 2; i < line.length; i += 2) {
        path.lineTo(line[i], line[i + 1]);
      }
      if (close) path.close();
      bounds[key] = bounds[key]?.expandToInclude(b) ?? b;
    }
    for (final e in paths.entries) {
      _tiles.add((bounds[e.key]!, e.value));
    }
    for (final t in _tiles) {
      all.addPath(t.$2, Offset.zero);
    }
  }

  final double cell;
  final _tiles = <(Rect, Path)>[];

  /// Everything in one path (for fills / clipping).
  final Path all = Path();

  bool get isEmpty => _tiles.isEmpty;

  int _key(Offset c) => ((c.dx / cell).floor() & 0xffff) << 16 | ((c.dy / cell).floor() & 0xffff);

  static Rect _bounds(Float32List p) {
    var l = p[0], t = p[1], r = p[0], b = p[1];
    for (var i = 2; i < p.length; i += 2) {
      if (p[i] < l) l = p[i];
      if (p[i] > r) r = p[i];
      if (p[i + 1] < t) t = p[i + 1];
      if (p[i + 1] > b) b = p[i + 1];
    }
    return Rect.fromLTRB(l, t, r, b);
  }

  /// Draws the cells overlapping [viewport] (world units). Fully visible → the merged path in one call.
  void draw(Canvas canvas, Rect viewport, Paint paint) {
    var visible = 0;
    for (final t in _tiles) {
      if (t.$1.overlaps(viewport)) visible++;
    }
    if (visible == 0) return;
    if (visible == _tiles.length) {
      canvas.drawPath(all, paint);
      return;
    }
    for (final t in _tiles) {
      if (t.$1.overlaps(viewport)) canvas.drawPath(t.$2, paint);
    }
  }

  static Path simple(Iterable<Float32List> lines, {bool close = false}) {
    final path = Path();
    for (final line in lines) {
      if (line.length < 4) continue;
      path.moveTo(line[0], line[1]);
      for (var i = 2; i < line.length; i += 2) {
        path.lineTo(line[i], line[i + 1]);
      }
      if (close) path.close();
    }
    return path;
  }
}
