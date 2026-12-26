import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';

/// Camera of the offline map: [center] in world units, [scale] = screen pixels per world unit (same meaning as
/// jsNGraph's scale, so the zoom thresholds carry over).
class MapController extends ChangeNotifier {
  MapController({Offset center = Offset.zero, double scale = 0.3})
    : _center = center, // ignore: prefer_initializing_formals
      _scale = scale; // ignore: prefer_initializing_formals

  static const minScale = 0.12;
  static const maxScale = 90.0;

  Offset _center;
  double _scale;
  Size _size = Size.zero;
  Ticker? _ticker;
  TickerProvider? _vsync;

  /// Set by the map when it knows the world bounds; until then fits are queued.
  Rect? _pendingFit;
  EdgeInsets _pendingPadding = EdgeInsets.zero;
  double? _pendingMaxScale;

  Offset get center => _center;
  double get scale => _scale;
  Size get size => _size;

  /// Visible world rectangle.
  Rect get viewport => Rect.fromCenter(center: _center, width: _size.width / _scale, height: _size.height / _scale);

  Offset toScreen(Offset world) => (world - _center) * _scale + _size.center(Offset.zero);

  Offset toWorld(Offset screen) => (screen - _size.center(Offset.zero)) / _scale + _center;

  void attach(TickerProvider vsync) => _vsync = vsync;

  /// Detaches [vsync] (if it is still the attached one: a newer map may already have taken over).
  void detach([TickerProvider? vsync]) {
    if (vsync != null && !identical(vsync, _vsync)) return;
    _ticker?.dispose();
    _ticker = null;
    _vsync = null;
  }

  /// Called by the map on layout.
  void setSize(Size size) {
    if (size == _size) return;
    final first = _size == Size.zero;
    _size = size;
    if (first && _pendingFit != null) {
      final r = _pendingFit!;
      _pendingFit = null;
      fit(r, padding: _pendingPadding, maxScale: _pendingMaxScale, animate: false);
      return;
    }
    if (!first) notifyListeners();
  }

  void jumpTo({Offset? center, double? scale}) {
    _stop();
    _center = center ?? _center;
    _scale = (scale ?? _scale).clamp(minScale, maxScale);
    notifyListeners();
  }

  /// Pan by a screen delta.
  void panBy(Offset screenDelta) {
    _center -= screenDelta / _scale;
    notifyListeners();
  }

  /// Zoom by [factor] keeping the world point under [focus] (screen) fixed.
  void zoomAt(Offset focus, double factor) {
    final before = toWorld(focus);
    _scale = (_scale * factor).clamp(minScale, maxScale);
    final after = toWorld(focus);
    _center += before - after;
    notifyListeners();
  }

  void stopAnimation() => _stop();

  void _stop() {
    _ticker?.dispose();
    _ticker = null;
  }

  /// Animated flight to [center] / [scale] (or instant without a ticker provider).
  void animateTo({Offset? center, double? scale, Duration duration = const Duration(milliseconds: 550)}) {
    final c1 = center ?? _center;
    final s1 = (scale ?? _scale).clamp(minScale, maxScale);
    final vsync = _vsync;
    if (vsync == null || _size == Size.zero) {
      jumpTo(center: c1, scale: s1);
      return;
    }
    _stop();
    final c0 = _center, s0 = _scale;
    final ls0 = math.log(s0), ls1 = math.log(s1);
    _ticker = vsync.createTicker((elapsed) {
      final t = (elapsed.inMicroseconds / duration.inMicroseconds).clamp(0.0, 1.0);
      final e = Curves.easeInOutCubic.transform(t);
      _scale = math.exp(ls0 + (ls1 - ls0) * e);
      _center = Offset.lerp(c0, c1, e)!;
      notifyListeners();
      if (t >= 1) _stop();
    })..start();
  }

  /// Inertia after a fling: [velocity] in screen px/s.
  void fling(Offset velocity) {
    final vsync = _vsync;
    if (vsync == null || velocity.distance < 80) return;
    _stop();
    var v = velocity;
    var last = Duration.zero;
    _ticker = vsync.createTicker((elapsed) {
      final dt = (elapsed - last).inMicroseconds / 1e6;
      last = elapsed;
      v *= math.pow(0.04, dt).toDouble(); // friction
      _center -= v * dt / _scale;
      notifyListeners();
      if (v.distance < 20) _stop();
    })..start();
  }

  /// Fits a world rectangle into the view.
  void fit(Rect world, {EdgeInsets padding = const EdgeInsets.all(24), double? maxScale, bool animate = true}) {
    if (_size == Size.zero) {
      _pendingFit = world;
      _pendingPadding = padding;
      _pendingMaxScale = maxScale;
      return;
    }
    final w = math.max(1.0, _size.width - padding.horizontal), h = math.max(1.0, _size.height - padding.vertical);
    var s = math.min(w / math.max(world.width, 1e-6), h / math.max(world.height, 1e-6));
    if (maxScale != null) s = math.min(s, maxScale);
    // Shift so the rect is centred inside the padded area.
    final shift = Offset(padding.left - padding.right, padding.top - padding.bottom) / 2 / s;
    final c = world.center - shift;
    animate ? animateTo(center: c, scale: s) : jumpTo(center: c, scale: s);
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }
}
