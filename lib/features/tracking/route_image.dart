import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../map/map_controller.dart';

/// One line of the legend under the map (colour of the track + text).
typedef LegendEntry = ({Color color, String text});

/// Value + label of a key figure ("4,2 km" / "Strecke").
typedef StatEntry = ({String value, String label});

/// Composes a shareable picture of a hike: the map snapshot on top, a card with name, date, legend and the key
/// figures below, and a small "Roamly" mark. Written as PNG to [out].
Future<File> buildRouteImage({
  required ui.Image map,
  required String title,
  required String subtitle,
  required List<StatEntry> stats,
  required List<LegendEntry> legend,
  required File out,
}) async {
  final w = map.width.toDouble();
  final k = w / 400; // design units → pixels (layout made for a 400 wide card)
  const bg = Color(0xfffbf8f2), ink = Color(0xff24231f), muted = Color(0xff6f6a60), accent = Color(0xffc8553d);

  TextPainter text(String s, double size, Color color, {FontWeight weight = FontWeight.w500, double? max}) =>
      TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(fontSize: size * k, color: color, fontWeight: weight, height: 1.2),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: max ?? w - 32 * k);

  final brand = text('Roamly', 12, accent, weight: FontWeight.w700);
  final titleTp = text(title, 20, ink, weight: FontWeight.w700, max: w - 32 * k - brand.width - 12 * k);
  final subTp = text(subtitle, 12.5, muted);
  final legendTps = [for (final l in legend) text(l.text, 12.5, ink, max: w / 2)];
  final statValue = [for (final s in stats) text(s.value, 17, ink, weight: FontWeight.w700, max: w / stats.length)];
  final statLabel = [for (final s in stats) text(s.label, 11, muted, max: w / stats.length)];

  final pad = 16 * k;
  var y = map.height + pad;
  final titleY = y;
  y += titleTp.height + 4 * k;
  final subY = y;
  y += subTp.height + (legend.isEmpty ? 0 : 10 * k);
  final legendY = y;
  if (legend.isNotEmpty) y += legendTps.map((t) => t.height).reduce((a, b) => a > b ? a : b) + 4 * k;
  y += 12 * k;
  final statsY = y;
  final statH =
      (statValue.isEmpty ? 0.0 : statValue.first.height) + 2 * k + (statLabel.isEmpty ? 0 : statLabel.first.height);
  y += statH + pad;
  final h = y;

  final rec = ui.PictureRecorder();
  final c = Canvas(rec, Rect.fromLTWH(0, 0, w, h));
  c.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = bg);
  c.drawImage(map, Offset.zero, Paint()..filterQuality = FilterQuality.high);
  c.drawRect(Rect.fromLTWH(0, map.height.toDouble(), w, 1.5 * k), Paint()..color = const Color(0x22000000));

  titleTp.paint(c, Offset(pad, titleY));
  subTp.paint(c, Offset(pad, subY));
  var x = pad;
  for (var i = 0; i < legend.length; i++) {
    final t = legendTps[i];
    final mid = legendY + t.height / 2;
    c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(x, mid - 2.5 * k, 20 * k, 5 * k), Radius.circular(2.5 * k)),
      Paint()..color = legend[i].color,
    );
    t.paint(c, Offset(x + 26 * k, legendY));
    x += 26 * k + t.width + 18 * k;
  }
  final col = (w - 2 * pad) / stats.length;
  for (var i = 0; i < stats.length; i++) {
    final cx = pad + col * i + col / 2;
    statValue[i].paint(c, Offset(cx - statValue[i].width / 2, statsY));
    statLabel[i].paint(c, Offset(cx - statLabel[i].width / 2, statsY + statValue[i].height + 2 * k));
  }
  brand.paint(c, Offset(w - pad - brand.width, titleY + 4 * k));

  final img = await rec.endRecording().toImage(w.round(), h.round());
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  await out.writeAsBytes(png!.buffer.asUint8List(), flush: true);
  return out;
}

/// Full-screen preview of the shareable hike picture: a square, always light map fitted to all lines, the card
/// below as it will look; "Teilen" renders and shares the PNG.
class RouteImagePreview extends StatefulWidget {
  const RouteImagePreview({
    super.key,
    required this.buildMap,
    required this.bounds,
    required this.controller,
    required this.tempDir,
    required this.title,
    required this.subtitle,
    required this.stats,
    required this.legend,
    required this.fileName,
    required this.onShare,
  });

  /// Builds the map widget for [controller] (the caller knows region, lines and photos).
  final Widget Function(BuildContext context) buildMap;
  final Rect bounds;
  final MapController controller;
  final String tempDir;
  final String title;
  final String subtitle;
  final List<StatEntry> stats;
  final List<LegendEntry> legend;
  final String fileName;

  /// Gets the finished PNG and shares it.
  final Future<void> Function(File png) onShare;

  @override
  State<RouteImagePreview> createState() => _RouteImagePreviewState();
}

class _RouteImagePreviewState extends State<RouteImagePreview> {
  final _key = GlobalKey();
  bool _ready = false, _busy = false;

  @override
  void initState() {
    super.initState();
    // padding leaves room for the photo pins above their points
    widget.controller.fit(
      widget.bounds,
      padding: const EdgeInsets.fromLTRB(28, 64, 28, 28),
      maxScale: 60,
      animate: false,
    );
    // give the detail tiles a moment to load before sharing
    Future<void>.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _ready = true);
    });
  }

  Future<void> _share(String tempDir) async {
    final boundary = _key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    setState(() => _busy = true);
    try {
      final map = await boundary.toImage(pixelRatio: 1080 / boundary.size.width);
      final file = await buildRouteImage(
        map: map,
        title: widget.title,
        subtitle: widget.subtitle,
        stats: widget.stats,
        legend: widget.legend,
        out: File('$tempDir/${widget.fileName}.png'),
      );
      map.dispose();
      await widget.onShare(file);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final light = ThemeData(colorSchemeSeed: const Color(0xffc8553d), brightness: Brightness.light);
    return Scaffold(
      appBar: AppBar(title: const Text('Wanderweg als Bild')),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final side = box.maxWidth < box.maxHeight - 260
                ? box.maxWidth
                : (box.maxHeight - 260).clamp(200.0, box.maxWidth);
            return SingleChildScrollView(
              child: Center(
                child: SizedBox(
                  width: side,
                  child: Theme(
                    data: light,
                    child: Material(
                      color: const Color(0xfffbf8f2),
                      elevation: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          RepaintBoundary(
                            key: _key,
                            child: SizedBox(width: side, height: side, child: widget.buildMap(context)),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.title,
                                  style: light.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                Text(widget.subtitle, style: light.textTheme.bodySmall),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 14,
                                  children: [
                                    for (final l in widget.legend)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(width: 18, height: 4, color: l.color),
                                          const SizedBox(width: 6),
                                          Text(l.text, style: light.textTheme.bodySmall),
                                        ],
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                                  children: [
                                    for (final s in widget.stats)
                                      Column(
                                        children: [
                                          Text(
                                            s.value,
                                            style: light.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                                          ),
                                          Text(s.label, style: light.textTheme.labelSmall),
                                        ],
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: _ready && !_busy ? () => _share(widget.tempDir) : null,
              icon: _busy || !_ready
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4))
                  : const Icon(Icons.share),
              label: Text(_ready ? 'Teilen' : 'Karte lädt …'),
            ),
          ),
        ),
      ),
    );
  }
}
