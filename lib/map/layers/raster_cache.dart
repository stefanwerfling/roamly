import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../map_controller.dart';

/// Keeps the heavy, static map layers (land, forest, roads, paths …) as one image.
///
/// Impeller re-tessellates every stroked path on every frame, and a detailed view has hundreds of thousands of line
/// segments: drawing them live makes panning crawl. Instead the layers are drawn once into an image a bit larger than
/// the screen; while the map moves only that image is moved and scaled. A new image is made when the camera rests,
/// when it would show the edge, or when the content changed (new tiles).
class WorldRasterCache extends ChangeNotifier {
  WorldRasterCache(this.camera) {
    camera.addListener(_onCamera);
  }

  final MapController camera;

  /// Draws the cached layers for a (virtual) camera. Set on every build.
  CustomPainter Function(MapController camera)? painterFor;

  /// What the layers show; a different key (by ==) means the image is stale.
  Object? contentKey;
  double pixelRatio = 1;

  ui.Image? _image;
  Rect _world = Rect.zero;
  double _scale = 0;
  Object? _key;
  Timer? _timer;
  DateTime? _pendingSince;

  /// The image (if any) and the world rectangle it shows.
  ui.Image? get image => _image;
  Rect get world => _world;

  /// Close enough in zoom that stretching the image still looks right.
  bool usableAt(double scale) => _image != null && scale / _scale < 2.5 && _scale / scale < 2.5;

  bool get _fresh =>
      _image != null &&
      _key == contentKey &&
      (camera.scale / _scale - 1).abs() < 0.02 &&
      _world.inflate(1e-6).contains(camera.viewport.topLeft) &&
      _world.inflate(1e-6).contains(camera.viewport.bottomRight);

  /// Call after [contentKey] / [painterFor] were updated (each build).
  void update() {
    if (!_fresh) _schedule(content: _key != contentKey);
  }

  void _onCamera() {
    if (!_fresh) _schedule();
  }

  bool get _covers =>
      _world.inflate(1e-6).contains(camera.viewport.topLeft) &&
      _world.inflate(1e-6).contains(camera.viewport.bottomRight) &&
      usableAt(camera.scale);

  void _schedule({bool content = false}) {
    if (_image == null) {
      _timer?.cancel();
      _timer = Timer(Duration.zero, _render);
      return;
    }
    _pendingSince ??= DateTime.now();
    final waited = DateTime.now().difference(_pendingSince!);
    // the image still covers the screen: wait until the camera rests (a new image costs one heavy frame).
    // the edge would show: refresh soon, even while the camera keeps moving.
    final edge = !_covers;
    if (edge && waited > const Duration(milliseconds: 300)) {
      _timer?.cancel();
      _timer = Timer(Duration.zero, _render);
      return;
    }
    _timer?.cancel();
    _timer = Timer(Duration(milliseconds: edge ? 60 : (content ? 250 : 180)), _render);
  }

  void _render() {
    _timer = null;
    _pendingSince = null;
    final build = painterFor;
    final size = camera.size;
    if (build == null || size == Size.zero) return;
    final s = camera.scale;
    final vp = camera.viewport;
    // half a screen of margin around the view: panning that far needs no new image
    final world = Rect.fromCenter(center: vp.center, width: vp.width * 1.6, height: vp.height * 1.6);
    final logical = Size(world.width * s, world.height * s);
    // stay below common GPU texture limits
    final ratio = math.min(pixelRatio, 4096 / math.max(logical.width, logical.height));
    final virtual = MapController(center: world.center, scale: s)..setSize(logical);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(ratio);
    build(virtual).paint(canvas, logical);
    final picture = recorder.endRecording();
    final img = picture.toImageSync((logical.width * ratio).ceil(), (logical.height * ratio).ceil());
    picture.dispose();
    virtual.dispose();
    _image?.dispose();
    _image = img;
    _world = world;
    _scale = s;
    _key = contentKey;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    camera.removeListener(_onCamera);
    _image?.dispose();
    _image = null;
    super.dispose();
  }
}

/// Paints the cached image where its world rectangle is on screen; falls back to drawing live when there is no usable
/// image yet (first frame, big zoom jump).
class CachedLayerPainter extends CustomPainter {
  CachedLayerPainter(this.cache, this.live, this.background) : super(repaint: Listenable.merge([cache.camera, cache]));

  final WorldRasterCache cache;
  final CustomPainter live;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final img = cache.image;
    final cam = cache.camera;
    if (img == null || !cache.usableAt(cam.scale)) {
      live.paint(canvas, size);
      return;
    }
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final w = cache.world;
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Rect.fromPoints(cam.toScreen(w.topLeft), cam.toScreen(w.bottomRight)),
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(CachedLayerPainter old) => old.cache != cache || old.background != background;
}

/// Two painters as one (base map + town plans go into the same image).
class StackedPainter extends CustomPainter {
  StackedPainter(this.painters);

  final List<CustomPainter> painters;

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in painters) {
      p.paint(canvas, size);
    }
  }

  @override
  bool shouldRepaint(StackedPainter old) => true;
}
