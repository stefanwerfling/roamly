import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../map/map_controller.dart';

/// Renders the widget under [boundary] to a PNG [out] that is [width] pixels wide.
Future<File> captureToPng(RenderRepaintBoundary boundary, File out, {double width = 1080}) async {
  final img = await boundary.toImage(pixelRatio: width / boundary.size.width);
  try {
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    await out.writeAsBytes(png!.buffer.asUint8List(), flush: true);
  } finally {
    img.dispose();
  }
  return out;
}

/// Preview of the shareable hike picture, exactly as it is shared: a square light map fitted to all lines, then
/// name and date and one block per person (figures + height profile). "Teilen" captures the whole card as PNG.
class RouteImagePreview extends StatefulWidget {
  const RouteImagePreview({
    super.key,
    required this.buildMap,
    required this.buildSections,
    required this.bounds,
    required this.controller,
    required this.tempDir,
    required this.title,
    required this.subtitle,
    required this.fileName,
    required this.onShare,
  });

  /// Builds the map widget for [controller] (the caller knows region, lines and photos).
  final Widget Function(BuildContext context) buildMap;

  /// The per-person blocks under the title (built inside the light theme of the card).
  final List<Widget> Function(BuildContext context) buildSections;
  final Rect bounds;
  final MapController controller;
  final String tempDir;
  final String title;
  final String subtitle;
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

  Future<void> _share() async {
    final boundary = _key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    setState(() => _busy = true);
    try {
      final file = await captureToPng(boundary, File('${widget.tempDir}/${widget.fileName}.png'));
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
            final side = box.maxWidth.clamp(200.0, 480.0);
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Center(
                child: SizedBox(
                  width: side,
                  child: RepaintBoundary(
                    key: _key,
                    child: Theme(
                      data: light,
                      child: Builder(
                        builder: (context) => Material(
                          color: const Color(0xfffbf8f2),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(width: side, height: side, child: widget.buildMap(context)),
                              const Divider(height: 1),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            widget.title,
                                            style: light.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                                          ),
                                          Text(widget.subtitle, style: light.textTheme.bodySmall),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      'Roamly',
                                      style: light.textTheme.labelLarge?.copyWith(
                                        color: const Color(0xffc8553d),
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              ...widget.buildSections(context),
                              const SizedBox(height: 10),
                            ],
                          ),
                        ),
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
              onPressed: _ready && !_busy ? _share : null,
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
