import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:path_drawing/path_drawing.dart';

import '../../data/regions/region_models.dart';
import '../map_controller.dart';
import '../map_style.dart';

// Tiers (from jsNGraph): 0 best highlights · 1 other highlights · 2 OSM with Wikipedia · 3 other OSM.
// TIER_MIN = zoom from which a place shows as a dot, TIER_ICON = zoom from which it gets its full marker.
const tierMin = [0.0, 0.0, 0.9, 1.8, 7, 16];
const tierIcon = [0.0, 0.75, 1.7, 4.5, 22, 45];
const tierRadius = [13.0, 11, 10, 9, 9, 8];

/// Caches (icon paths, label layouts) and the last frame's marker positions for hit-testing. Lives as long as the map.
class MarkerCache {
  final _icons = <String, Path>{};
  final _labels = <String, TextPainter>{};
  List<({Place place, Offset pos, double r})> drawn = const [];

  Path icon(PlaceCategory c) => _icons.putIfAbsent(c.id, () => parseSvgPathData(c.icon));

  TextPainter label(
    String key,
    String text,
    double size,
    Color color,
    Color halo, {
    FontWeight weight = FontWeight.w600,
  }) {
    final hit = _labels[key];
    if (hit != null) return hit;
    if (_labels.length > 600) _labels.clear();
    final tp = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(
            text: text,
            style: TextStyle(
              fontSize: size,
              fontWeight: weight,
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = size * 0.35
                ..strokeJoin = StrokeJoin.round
                ..color = halo,
            ),
          ),
        ],
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 180);
    final fg = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: size, fontWeight: weight, color: color),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 180);
    _labels['$key/fg'] = fg;
    _labels[key] = tp;
    return tp;
  }

  TextPainter fg(String key) => _labels['$key/fg']!;

  void clearLabels() => _labels.clear();

  /// Nearest drawn marker within reach of [screen].
  Place? hitTest(Offset screen, {double slop = 10}) {
    Place? best;
    var bd = double.infinity;
    for (final m in drawn.reversed) {
      final d = (m.pos - screen).distance;
      if (d <= m.r + slop && d < bd) {
        bd = d;
        best = m.place;
      }
    }
    return best;
  }
}

class MarkerLayerPainter extends CustomPainter {
  MarkerLayerPainter({
    required this.camera,
    required this.places,
    required this.categories,
    required this.style,
    required this.cache,
    this.selected,
    this.saved = const {},
    this.villages = const [],
  }) : super(repaint: camera);

  final MapController camera;

  /// Already filtered (categories, search), ordered from least to most important.
  final List<Place> places;
  final Map<String, PlaceCategory> categories;
  final MapStyle style;
  final MarkerCache cache;
  final String? selected;
  final Set<String> saved;

  /// Settlement names, labelled after the places (lower priority) from [villageFrom] on.
  final List<Village> villages;

  /// Zoom from which a settlement of a rank (town, village, suburb, hamlet) gets its name.
  static const villageFrom = [2.6, 5.0, 8.0, 11.0];

  double get _grow => math.pow(camera.scale, 0.12).toDouble().clamp(0.85, 1.3);

  @override
  void paint(Canvas canvas, Size size) {
    final s = camera.scale;
    final vp = Offset.zero & size;
    final reach = vp.inflate(30);
    final g = _grow;
    final dots = <(Offset, Color)>[];
    final full = <(Place, Offset)>[];
    Place? sel;
    Offset? selPos;
    // cull in world units first: cheap compare, no allocation, before any id lookups (6000+ places per frame)
    final worldReach = camera.viewport.inflate(30 / s);
    for (final p in places) {
      if (!worldReach.contains(p.world)) continue;
      final hot = p.id == selected || saved.contains(p.id);
      if (!hot && s < tierMin[p.tier]) continue;
      final pos = camera.toScreen(p.world);
      if (!reach.contains(pos)) continue;
      if (p.id == selected) {
        sel = p;
        selPos = pos;
        continue;
      }
      if (hot || s >= tierIcon[p.tier]) {
        full.add((p, pos));
      } else {
        dots.add((pos, categories[p.cat]?.color ?? const Color(0xff888888)));
      }
    }

    // Declutter: most important first; a marker overlapping an already placed one becomes a dot
    // (saved places always keep their marker).
    full.sort((a, b) => a.$1.tier.compareTo(b.$1.tier));
    final placed = <(Offset, double)>[if (selPos != null && sel != null) (selPos, tierRadius[sel.tier] * g * 1.15)];
    final kept = <(Place, Offset)>[];
    for (final e in full) {
      final (p, pos) = e;
      final r = tierRadius[p.tier] * g;
      final clash = placed.any((q) => (q.$1 - pos).distance < (q.$2 + r) * 0.8);
      if (clash && !saved.contains(p.id)) {
        dots.add((pos, categories[p.cat]?.color ?? const Color(0xff888888)));
        continue;
      }
      placed.add((pos, r));
      kept.add(e);
    }
    full
      ..clear()
      ..addAll(kept.reversed); // least important first so highlights end up on top
    // dots
    final ring = Paint()..color = style.markerRing;
    final dotPaint = Paint();
    for (final (pos, color) in dots) {
      canvas.drawCircle(pos, 3.6 * g + 1, ring);
      canvas.drawCircle(pos, 3.6 * g, dotPaint..color = color);
    }

    final drawn = <({Place place, Offset pos, double r})>[];
    for (final (p, pos) in full) {
      final r = tierRadius[p.tier] * g;
      _marker(canvas, p, pos, r, selected: false);
      drawn.add((place: p, pos: pos, r: r));
    }
    if (sel != null && selPos != null) {
      final r = tierRadius[sel.tier] * g * 1.15;
      _marker(canvas, sel, selPos, r, selected: true);
      drawn.add((place: sel, pos: selPos, r: r));
    }

    // labels: most important first, skip collisions
    final labelled = <(Place, Offset, double)>[
      if (sel != null && selPos != null) (sel, selPos, tierRadius[sel.tier] * g * 1.15),
      for (final (p, pos) in full.reversed)
        if (p.tier == 0 || s >= tierIcon[p.tier] * 1.35 || saved.contains(p.id)) (p, pos, tierRadius[p.tier] * g),
    ];
    // labels avoid markers too
    final taken = <Rect>[for (final (c, r) in placed) Rect.fromCircle(center: c, radius: r * 0.9)];
    void label(Place p, Offset pos, double r) {
      final fs = p.tier == 0 ? 12.5 : 11.5;
      final key = '${p.id}/${style.dark}';
      final halo = cache.label(
        key,
        p.name,
        fs,
        style.label,
        style.halo,
        weight: p.tier == 0 ? FontWeight.w700 : FontWeight.w600,
      );
      final at = Offset(pos.dx - halo.width / 2, pos.dy + r + 2);
      final rect = at & halo.size;
      if (p.id != selected && taken.any((t) => t.overlaps(rect))) return;
      taken.add(rect);
      halo.paint(canvas, at);
      cache.fg(key).paint(canvas, at);
    }

    // Order: selected, highlights and saved places, then settlement names (orientation), then all other places.
    bool important(Place p) => p.id == selected || p.tier <= 1 || saved.contains(p.id);
    for (final (p, pos, r) in labelled) {
      if (important(p)) label(p, pos, r);
    }
    _villageLabels(canvas, size, taken);
    for (final (p, pos, r) in labelled) {
      if (!important(p)) label(p, pos, r);
    }
    cache.drawn = drawn;
  }

  void _villageLabels(Canvas canvas, Size size, List<Rect> taken) {
    final s = camera.scale;
    if (villages.isEmpty || s < villageFrom[0]) return;
    final vp = (Offset.zero & size).inflate(40);
    var n = 0;
    // villages are sorted by rank and population, so important ones claim their space first
    for (final v in villages) {
      final rank = v.rank;
      if (s < villageFrom[rank]) continue;
      final pos = camera.toScreen(v.world);
      if (!vp.contains(pos)) continue;
      final fs = rank == 0 ? 13.0 : (rank == 1 ? 12.0 : 11.0);
      final key = 'v:${v.name}/$rank/${style.dark}';
      final halo = cache.label(
        key,
        v.name,
        fs,
        style.cText,
        style.halo,
        weight: rank == 0 ? FontWeight.w700 : (rank == 1 ? FontWeight.w600 : FontWeight.w500),
      );
      // centred on the point; if a marker sits there (often the village church), try above, then below
      final h = halo.height;
      Offset? at;
      for (final dy in [-h / 2, -h - 16, 16.0]) {
        final cand = Offset(pos.dx - halo.width / 2, pos.dy + dy);
        final rect = (cand & halo.size).inflate(3);
        if (taken.any((t) => t.overlaps(rect))) continue;
        taken.add(rect);
        at = cand;
        break;
      }
      if (at == null) continue;
      halo.paint(canvas, at);
      cache.fg(key).paint(canvas, at);
      if (++n > 120) break;
    }
  }

  void _marker(Canvas canvas, Place p, Offset pos, double r, {required bool selected}) {
    final cat = categories[p.cat];
    final color = cat?.color ?? const Color(0xff888888);
    if (selected) {
      canvas.drawCircle(pos, r + 9, Paint()..color = color.withValues(alpha: 0.22));
      canvas.drawCircle(
        pos,
        r + 4,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = color,
      );
    }
    canvas.drawCircle(pos.translate(0, 1), r + 1.5, Paint()..color = const Color(0x33000000));
    canvas.drawCircle(
      pos,
      r + 1.5,
      Paint()..color = selected ? (style.dark ? const Color(0xffffffff) : const Color(0xff24231f)) : style.markerRing,
    );
    canvas.drawCircle(pos, r, Paint()..color = color);
    if (cat != null) {
      final k = r * 2 * 0.62 / 24;
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.scale(k);
      canvas.translate(-12, -12);
      canvas.drawPath(
        cache.icon(cat),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xffffffff),
      );
      canvas.restore();
    }
    if (saved.contains(p.id)) {
      final b = pos + Offset(r * 0.75, -r * 0.75);
      canvas.drawCircle(b, 5.5, Paint()..color = style.markerRing);
      canvas.drawCircle(b, 4.2, Paint()..color = const Color(0xffe0a640));
    }
    if (p.unesco && camera.scale > 0.9) {
      final b = pos + Offset(-r * 0.75, -r * 0.75);
      canvas.drawCircle(b, 5.5, Paint()..color = style.markerRing);
      canvas.drawCircle(b, 4.2, Paint()..color = const Color(0xff1f5fa8));
    }
  }

  @override
  bool shouldRepaint(MarkerLayerPainter old) =>
      old.places != places ||
      old.selected != selected ||
      old.saved != saved ||
      old.style != style ||
      old.villages != villages;
}
