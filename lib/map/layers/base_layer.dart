import 'dart:math' as math;

import 'package:flutter/foundation.dart' show Listenable;
import 'package:flutter/rendering.dart';

import '../../data/regions/region_models.dart';
import '../map_controller.dart';
import '../map_style.dart';
import '../tiled_path.dart';

double _clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

/// Zoom where town plans start to fade in / are fully shown.
const cityFrom = 5.5, cityFull = 9.0;
double cityAlpha(double s) => _clamp01((s - cityFrom) / (cityFull - cityFrom));

/// Which optional layers are shown.
class MapLayers {
  const MapLayers({this.roads = true, this.rail = true, this.trails = true, this.parks = true, this.kreise = true});

  final bool roads, rail, trails, parks, kreise;

  MapLayers copyWith({bool? roads, bool? rail, bool? trails, bool? parks, bool? kreise}) => MapLayers(
    roads: roads ?? this.roads,
    rail: rail ?? this.rail,
    trails: trails ?? this.trails,
    parks: parks ?? this.parks,
    kreise: kreise ?? this.kreise,
  );
}

/// Paths of the state map, built once per region.
class BaseMapPaths {
  BaseMapPaths(RegionGeometry g)
    : outline = TiledPath.simple(g.outline.lines, close: true),
      states = TiledPath(g.states),
      kreise = TiledPath(g.kreise),
      lakes = TiledPath.simple(g.lakes.expand((l) => l.lines), close: true),
      parks = TiledPath.simple(g.parks.expand((l) => l.lines), close: true),
      riversBig = TiledPath(Shape(g.rivers.where(_isBig).expand((r) => r.lines).toList())),
      riversSmall = TiledPath(Shape(g.rivers.where((r) => !_isBig(r)).expand((r) => r.lines).toList())),
      motorway = TiledPath(g.roads['motorway'] ?? Shape(const [])),
      trunk = TiledPath(g.roads['trunk'] ?? Shape(const [])),
      primary = TiledPath(Shape([...?g.roads['primary']?.lines, ...?g.roads['secondary']?.lines])),
      rail = TiledPath(g.rail),
      trails = {for (final t in g.trails) t.id: (t.shape.bounds, TiledPath.simple(t.shape.lines))};

  final Path outline;
  final TiledPath states, kreise;
  final Path lakes, parks;
  final TiledPath riversBig, riversSmall, motorway, trunk, primary, rail;
  final Map<String, (Rect, Path)> trails;

  /// Rivers drawn at every zoom (as in jsNGraph).
  static const _big = {
    'Saale', 'Werra', 'Unstrut', 'Weiße Elster', 'Ilm', 'Gera', 'Schwarza', 'Helme', 'Wipper', 'Pleiße', 'Hörsel', //
    'Orla', 'Wilde Gera', 'Zahme Gera', 'Felda', 'Ulster', 'Itz', 'Steinach', 'Loquitz', 'Sormitz', 'Zorge', 'Leine',
    'Wipfra',
    'Apfelstädt',
    'Nesse',
    'Schleuse',
    'Hasel',
    'Lauter',
    'Roda',
    'Sprotte',
    'Weida',
    'Göltzsch',
    'Main',
    'Fulda',
  };
  static bool _isBig(Shape r) => _big.contains(r.name);
}

abstract class WorldPainter extends CustomPainter {
  WorldPainter(this.camera, {Listenable? repaint}) : super(repaint: repaint ?? camera);

  final MapController camera;

  void withWorld(Canvas canvas, Size size, void Function(double s, Rect viewport) draw) {
    final s = camera.scale;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(s);
    canvas.translate(-camera.center.dx, -camera.center.dy);
    draw(s, camera.viewport.inflate(20 / s));
    canvas.restore();
  }
}

Paint _stroke(Color c, double w) => Paint()
  ..style = PaintingStyle.stroke
  ..color = c
  ..strokeWidth = w
  ..strokeJoin = StrokeJoin.round
  ..strokeCap = StrokeCap.round
  ..isAntiAlias = true;

Paint _fill(Color c) => Paint()
  ..style = PaintingStyle.fill
  ..color = c;

Color _a(Color c, double a) => c.withValues(alpha: c.a * a);

/// Zoom where the detail tiles (forest, settlements, small roads, tracks, paths) fade in.
double detailAreaAlpha(double s) => _clamp01((s - 3.5) / 1.5);
double detailRoadAlpha(double s) => _clamp01((s - 5) / 2);
double detailTrackAlpha(double s) => _clamp01((s - 7) / 3);
double detailPathAlpha(double s) => _clamp01((s - 10) / 4);

class BaseLayerPainter extends WorldPainter {
  BaseLayerPainter(
    super.camera, {
    required this.paths,
    required this.style,
    required this.layers,
    this.tiles = const [],
    this.hasDetail = false,
    this.metre = 0,
  });

  final BaseMapPaths paths;
  final MapStyle style;
  final MapLayers layers;

  /// Loaded detail tiles (same structure as town plans).
  final List<PlanPaths> tiles;

  /// The region has detail tiles: then roads and rivers of the state map stay visible when zoomed in (outside the
  /// town plans nothing else would draw them).
  final bool hasDetail;

  /// World units per metre.
  final double metre;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, _fill(style.land));
    withWorld(canvas, size, (s, vp) {
      final u = 1 / s;
      final ca = hasDetail ? 0.0 : cityAlpha(s);
      final p = paths, st = style;
      canvas.drawPath(p.outline, _fill(st.th));
      if (layers.parks && s < 9) {
        canvas.drawPath(p.parks, _fill(st.park));
      }
      _tileFills(canvas, s, vp);
      if (layers.kreise) p.kreise.draw(canvas, vp, _stroke(st.kreis, 1.0 * u));
      p.states.draw(canvas, vp, _stroke(st.landLine, 1.2 * u));
      canvas.drawPath(p.lakes, _fill(st.lake));
      if (s > 1.3 && ca < 1) {
        p.riversSmall.draw(canvas, vp, _stroke(st.river, math.min(2.5 * u, math.max(0.7 * u, 1.2 * math.pow(u, 0.7)))));
      }
      p.riversBig.draw(canvas, vp, _stroke(st.river, math.min(4 * u, math.max(1.4 * u, 2.4 * math.pow(u, 0.6)))));
      _tileLines(canvas, s, vp);

      if ((layers.rail && s > 1.1 && ca < 1) || (layers.roads && ca < 1)) {
        canvas.save();
        canvas.clipPath(p.outline);
        if (layers.rail && s > 1.1 && ca < 1) {
          p.rail.draw(canvas, vp, _stroke(_a(st.rail, 1 - ca), 1.6 * u));
          p.rail.draw(canvas, vp, _stroke(_a(st.th, 1 - ca), 0.6 * u));
        }
        if (layers.roads && ca < 1) {
          final alpha = 1 - ca * 0.85;
          final k = s.clamp(0.6, 1.4);
          if (s > 1.25) {
            final pa = alpha * _clamp01((s - 1.25) / 0.5);
            p.primary.draw(canvas, vp, _stroke(_a(st.primaryCase, pa), 2.4 * k * u));
            p.primary.draw(canvas, vp, _stroke(_a(st.primary, pa), 1.4 * k * u));
          }
          final mc = _stroke(_a(st.motorwayCase, alpha), 3.2 * k * u), mf = _stroke(_a(st.motorway, alpha), 2 * k * u);
          p.motorway.draw(canvas, vp, mc);
          if (s > 0.9) p.trunk.draw(canvas, vp, mc);
          p.motorway.draw(canvas, vp, mf);
          if (s > 0.9) p.trunk.draw(canvas, vp, mf);
        }
        canvas.restore();
      }
      canvas.drawPath(p.outline, _stroke(st.thLine, 2.2 * u));
    });
  }

  void _tileFills(Canvas canvas, double s, Rect vp) {
    final a = detailAreaAlpha(s);
    if (a <= 0 || tiles.isEmpty) return;
    final st = style;
    final settlement = _fill(_a(st.cSettlement, a)), green = _fill(_a(st.cGreen, a));
    final forest = _fill(_a(st.cForest, a)), water = _fill(_a(st.cWater, a));
    for (final t in tiles) {
      if (!t.plan.bounds.overlaps(vp)) continue;
      t.fill('settlement').draw(canvas, vp, settlement);
      t.fill('green').draw(canvas, vp, green);
      t.fill('forest').draw(canvas, vp, forest);
      t.fill('water').draw(canvas, vp, water);
    }
  }

  void _tileLines(Canvas canvas, double s, Rect vp) {
    if (tiles.isEmpty) return;
    final u = 1 / s;
    double w(double metres, double minPx) => math.max(metres * metre, minPx * u);
    final st = style;
    final ar = detailRoadAlpha(s), at = detailTrackAlpha(s), ap = detailPathAlpha(s), aa = detailAreaAlpha(s);
    if (aa <= 0) return;
    final visible = [
      for (final t in tiles)
        if (t.plan.bounds.overlaps(vp)) t,
    ];
    final stream = _stroke(_a(st.cWater, aa), w(2.5, 0.7));
    for (final t in visible) {
      t.line('stream').draw(canvas, vp, stream);
    }
    if (ap > 0) {
      final foot = _stroke(_a(st.cFoot, ap * 0.9), w(1.5, 0.9));
      for (final t in visible) {
        t.line('path').draw(canvas, vp, foot);
      }
    }
    if (at > 0) {
      final track = _stroke(_a(st.cTrack, at), w(2.5, 1.0));
      for (final t in visible) {
        t.line('track').draw(canvas, vp, track);
      }
    }
    if (ar > 0) {
      final cas = _stroke(_a(st.cCase, ar), w(8, 1.8)), fill = _stroke(_a(st.cMinor, ar), w(6, 1.0));
      for (final t in visible) {
        t.line('minor').draw(canvas, vp, cas);
      }
      for (final t in visible) {
        t.line('minor').draw(canvas, vp, fill);
      }
    }
  }

  @override
  bool shouldRepaint(BaseLayerPainter old) =>
      old.paths != paths ||
      old.style != style ||
      old.layers != layers ||
      old.camera != camera ||
      old.tiles != tiles ||
      old.hasDetail != hasDetail;
}

/// Hiking trails: all thin once zoomed in, the selected one bold at any zoom.
class TrailLayerPainter extends WorldPainter {
  TrailLayerPainter(super.camera, {required this.paths, required this.style, required this.showAll, this.selected});

  final BaseMapPaths paths;
  final MapStyle style;
  final bool showAll;
  final String? selected;

  @override
  void paint(Canvas canvas, Size size) {
    withWorld(canvas, size, (s, vp) {
      final u = 1 / s, ca = cityAlpha(s);
      if (showAll && s > 1.1) {
        final paint = _stroke(_a(style.trail, 0.55 + 0.3 * ca), (1.3 + 0.7 * ca) * u);
        for (final (b, path) in paths.trails.values) {
          if (b.overlaps(vp)) canvas.drawPath(path, paint);
        }
      }
      final sel = selected == null ? null : paths.trails[selected];
      if (sel != null) {
        canvas.drawPath(sel.$2, _stroke(_a(style.trail, 0.27), 11 * u));
        canvas.drawPath(sel.$2, _stroke(style.trail, 3.2 * u));
      }
    });
  }

  @override
  bool shouldRepaint(TrailLayerPainter old) =>
      old.paths != paths || old.style != style || old.showAll != showAll || old.selected != selected;
}

/// Paths of one town plan.
/// The `Path`s of one town plan or detail tile, built a layer at a time ([step]) so a burst of loaded tiles never
/// blocks the UI thread: building all layers of a dense tile at once takes far longer than a frame.
class PlanPaths {
  PlanPaths(this.plan, {this.fillKeys = allFills, this.lineKeys = allLines});

  /// Only what the detail-tile painter draws (no buildings, rails, …).
  PlanPaths.detail(TownPlan plan)
    : this(
        plan,
        fillKeys: const ['settlement', 'green', 'forest', 'water'],
        lineKeys: const ['stream', 'path', 'track', 'minor'],
      );

  static const allFills = ['settlement', 'forest', 'green', 'cemetery', 'pitch', 'water', 'building'];
  static const allLines = ['river', 'stream', 'track', 'path', 'minor', 'pedestrian', 'major', 'tram', 'rail', 'wall'];
  static final _empty = TiledPath(Shape(const []));

  final TownPlan plan;
  final List<String> fillKeys, lineKeys;
  final _fills = <String, TiledPath>{};
  final _lines = <String, TiledPath>{};
  int _next = 0;

  /// Layers not built yet are drawn as empty.
  TiledPath fill(String k) => _fills[k] ?? _empty;
  TiledPath line(String k) => _lines[k] ?? _empty;

  bool get ready => _next >= fillKeys.length + lineKeys.length;

  /// Builds the next layer; false when everything is built.
  bool step() {
    if (ready) return false;
    final i = _next++;
    if (i < fillKeys.length) {
      final k = fillKeys[i];
      _fills[k] = TiledPath(plan.layers[k] ?? Shape(const []), cell: 4, close: true);
    } else {
      final k = lineKeys[i - fillKeys.length];
      _lines[k] = TiledPath(plan.layers[k] ?? Shape(const []), cell: 4);
    }
    return !ready;
  }

  /// Builds everything at once (tests, small plans).
  PlanPaths buildAll() {
    while (step()) {}
    return this;
  }
}

class PlanLayerPainter extends WorldPainter {
  PlanLayerPainter(super.camera, {required this.plans, required this.style, required this.metre});

  final List<PlanPaths> plans;
  final MapStyle style;

  /// World units per metre.
  final double metre;

  @override
  void paint(Canvas canvas, Size size) {
    final a = cityAlpha(camera.scale);
    if (a <= 0 || plans.isEmpty) return;
    withWorld(canvas, size, (s, vp) {
      final u = 1 / s;
      double w(double metres, double minPx) => math.max(metres * metre, minPx * u);
      final st = style;
      Paint f(Color c) => _fill(_a(c, a));
      Paint l(Color c, double width) => _stroke(_a(c, a), width);
      for (final p in plans) {
        if (!p.plan.bounds.overlaps(vp)) continue;

        p.fill('forest').draw(canvas, vp, f(st.cForest));
        p.fill('green').draw(canvas, vp, f(st.cGreen));
        p.fill('cemetery').draw(canvas, vp, f(st.cCemetery));
        p.fill('pitch').draw(canvas, vp, f(st.cPitch));
        p.fill('water').draw(canvas, vp, f(st.cWater));
        p.line('river').draw(canvas, vp, l(st.cWater, w(12, 1.6)));
        p.line('stream').draw(canvas, vp, l(st.cWater, w(3, 0.8)));
        if (s > 22) p.line('path').draw(canvas, vp, l(st.cPath, w(1.2, 0.6)));
        p.line('minor').draw(canvas, vp, l(st.cCase, w(9.5, 1.8)));
        p.line('pedestrian').draw(canvas, vp, l(st.cCase, w(8.5, 1.6)));
        p.line('major').draw(canvas, vp, l(st.cMajorCase, w(15, 2.6)));
        p.line('minor').draw(canvas, vp, l(st.cMinor, w(7.5, 1.1)));
        p.line('pedestrian').draw(canvas, vp, l(st.cPed, w(6.5, 1)));
        p.line('major').draw(canvas, vp, l(st.cMajor, w(12, 1.8)));
        p.line('tram').draw(canvas, vp, l(st.cTram, w(1.2, 0.8)));
        p.line('rail').draw(canvas, vp, l(st.cRail, w(3, 1.4)));
        final ba = _clamp01((s - 11) / 6);
        if (ba > 0) {
          p.fill('building').draw(canvas, vp, _fill(_a(st.cBuilding, a * ba)));
          if (s > 30) p.fill('building').draw(canvas, vp, _stroke(_a(st.cBuildingLine, a * ba), 0.7 * u));
        }
        p.line('wall').draw(canvas, vp, l(st.cWall, w(3.5, 2)));
      }
    });
  }

  @override
  bool shouldRepaint(PlanLayerPainter old) => old.plans != plans || old.style != style;
}
