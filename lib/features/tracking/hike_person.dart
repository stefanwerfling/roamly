import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/geo/geo_math.dart';
import '../../data/models/photo.dart';
import '../../data/models/track.dart';
import '../../services/step_service.dart';

/// Elevation over distance from the GPS points of one track (smoothed), ready to draw.
class ElevationSeries {
  ElevationSeries._(this.distM, this.eleM, this.times);

  /// Cumulative distance in metres and the elevation at that point.
  final List<double> distM, eleM;
  final List<DateTime> times;

  /// Where along the track the walker was at [t] (nearest sample), or null if [t] is outside the recording.
  double? distanceAt(DateTime t) {
    if (isEmpty) return null;
    const slack = Duration(minutes: 2);
    if (t.isBefore(times.first.subtract(slack)) || t.isAfter(times.last.add(slack))) return null;
    var best = 0;
    for (var i = 1; i < times.length; i++) {
      if (times[i].difference(t).abs() < times[best].difference(t).abs()) best = i;
    }
    return distM[best];
  }

  bool get isEmpty => distM.length < 2;
  double get totalM => distM.isEmpty ? 0 : distM.last;
  double get minEle => eleM.reduce(math.min);
  double get maxEle => eleM.reduce(math.max);

  factory ElevationSeries.of(List<TrackPoint> pts) {
    final d = <double>[], e = <double>[];
    final ts = <DateTime>[];
    var acc = 0.0;
    TrackPoint? prev;
    for (final p in pts) {
      if (prev != null && prev.segment == p.segment) acc += GeoMath.distanceM(prev.lat, prev.lon, p.lat, p.lon);
      prev = p;
      final ele = p.ele;
      if (ele == null) continue;
      d.add(acc);
      e.add(ele);
      ts.add(p.time);
    }
    // GPS altitude is noisy: moving average over ~7 points
    const w = 3;
    final smooth = [
      for (var i = 0; i < e.length; i++)
        () {
          final a = math.max(0, i - w), b = math.min(e.length - 1, i + w);
          var s = 0.0;
          for (var j = a; j <= b; j++) {
            s += e[j];
          }
          return s / (b - a + 1);
        }(),
    ];
    return ElevationSeries._(d, smooth, ts);
  }
}

/// Height profile of one person's track: filled area in their colour, min/max height and the distance.
class ElevationProfile extends StatelessWidget {
  const ElevationProfile({
    super.key,
    required this.series,
    required this.color,
    this.photoAt = const [],
    this.height = 120,
  });

  final ElevationSeries series;
  final Color color;

  /// Distances (m) where photos were taken: drawn as small dashed lines.
  final List<double> photoAt;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (series.isEmpty) {
      return SizedBox(
        height: 40,
        child: Center(child: Text('Keine Höhendaten aufgezeichnet', style: theme.textTheme.bodySmall)),
      );
    }
    return SizedBox(
      height: height,
      child: CustomPaint(
        size: Size.infinite,
        painter: _ProfilePainter(
          series,
          color,
          photoAt,
          theme.colorScheme.outlineVariant,
          theme.textTheme.labelSmall!.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _ProfilePainter extends CustomPainter {
  _ProfilePainter(this.s, this.color, this.photoAt, this.grid, this.label);

  final ElevationSeries s;
  final List<double> photoAt;
  final Color color, grid;
  final TextStyle label;

  TextPainter _text(String t) => TextPainter(
    text: TextSpan(text: t, style: label),
    textDirection: TextDirection.ltr,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final lo = s.minEle, hi = s.maxEle;
    // at least 20 m of range, so a flat walk does not look like mountains
    final span = math.max(20.0, hi - lo);
    final bottom = (lo + hi) / 2 - span / 2 - span * 0.1, top = bottom + span * 1.2;
    final topLabel = _text('${hi.round()} m'), lowLabel = _text('${lo.round()} m');
    final left = math.max(topLabel.width, lowLabel.width) + 8;
    const bottomPad = 18.0;
    final chart = Rect.fromLTRB(left, 4, size.width, size.height - bottomPad);
    final total = s.totalM <= 0 ? 1 : s.totalM;
    Offset at(int i) => Offset(
      chart.left + s.distM[i] / total * chart.width,
      chart.bottom - (s.eleM[i] - bottom) / (top - bottom) * chart.height,
    );

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final yHi = chart.bottom - (hi - bottom) / (top - bottom) * chart.height;
    final yLo = chart.bottom - (lo - bottom) / (top - bottom) * chart.height;
    canvas.drawLine(Offset(chart.left, yHi), Offset(chart.right, yHi), gridPaint);
    canvas.drawLine(Offset(chart.left, yLo), Offset(chart.right, yLo), gridPaint);
    topLabel.paint(canvas, Offset(0, yHi - topLabel.height / 2));
    lowLabel.paint(canvas, Offset(0, yLo - lowLabel.height / 2));

    final line = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < s.distM.length; i++) {
      line.lineTo(at(i).dx, at(i).dy);
    }
    final area = Path.from(line)
      ..lineTo(at(s.distM.length - 1).dx, chart.bottom)
      ..lineTo(at(0).dx, chart.bottom)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.45), color.withValues(alpha: 0.05)],
        ).createShader(chart),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );

    // photos: thin dashed line from the profile down to the axis, with a small dot on the profile
    final dash = Paint()
      ..color = label.color!.withValues(alpha: 0.7)
      ..strokeWidth = 1.2;
    for (final d in photoAt) {
      final x = chart.left + d / total * chart.width;
      var i = 0;
      while (i < s.distM.length - 1 && s.distM[i + 1] < d) {
        i++;
      }
      final y = at(i).dy;
      for (var yy = y + 3; yy < chart.bottom; yy += 6) {
        canvas.drawLine(Offset(x, yy), Offset(x, math.min(yy + 3, chart.bottom)), dash);
      }
      canvas.drawCircle(Offset(x, y), 2.6, Paint()..color = color);
      canvas.drawCircle(
        Offset(x, y),
        2.6,
        Paint()
          ..color = label.color!
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }

    final zero = _text('0'), end = _text(GeoMath.formatDistance(s.totalM));
    zero.paint(canvas, Offset(chart.left, chart.bottom + 3));
    end.paint(canvas, Offset(chart.right - end.width, chart.bottom + 3));
  }

  @override
  bool shouldRepaint(_ProfilePainter old) => old.s != s || old.color != color || old.photoAt != photoAt;
}

/// One person's part of a hike: name in their colour, key figures (with steps) and the height profile.
class HikePersonSection extends StatelessWidget {
  const HikePersonSection({
    super.key,
    required this.track,
    required this.points,
    required this.name,
    required this.color,
    this.photos = const [],
  });

  final Track track;
  final List<TrackPoint> points;

  /// This person's photos of the hike (marked in the height profile).
  final List<Photo> photos;
  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = track;
    final avg = t.movingS > 0 ? t.distanceM / t.movingS * 3.6 : 0.0;
    final steps = t.steps ?? estimateSteps(t.distanceM);
    Widget stat(String v, String l) => Expanded(
      child: Column(
        children: [
          Text(
            v,
            maxLines: 1,
            overflow: TextOverflow.fade,
            softWrap: false,
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          Text(l, style: theme.textTheme.labelSmall),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 22,
                height: 5,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
              ),
              const SizedBox(width: 8),
              Text(name, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              stat(GeoMath.formatDistance(t.distanceM), 'Strecke'),
              stat(GeoMath.formatDuration(Duration(seconds: t.movingS)), 'Zeit'),
              stat('${t.steps == null ? '≈ ' : ''}${formatSteps(steps)}', 'Schritte'),
              stat('${t.ascentM.round()} m', 'Aufstieg'),
              stat(avg.toStringAsFixed(1).replaceAll('.', ','), 'Ø km/h'),
            ],
          ),
          const SizedBox(height: 10),
          () {
            final series = ElevationSeries.of(points);
            return ElevationProfile(
              series: series,
              color: color,
              photoAt: [for (final p in photos) ?series.distanceAt(p.takenAt)],
            );
          }(),
        ],
      ),
    );
  }
}

/// 12345 → "12.345"
String formatSteps(int n) {
  final s = n.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return b.toString();
}
