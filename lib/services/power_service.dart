import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What the battery saver currently does to location.
class PowerStatus {
  const PowerStatus({this.powerSave = false, this.locationMode = 0, this.unrestricted = true});

  final bool powerSave;

  /// Android PowerManager.LOCATION_MODE_*: 1 = GPS off with screen off, 2 = all location off with screen off,
  /// 3 = foreground only (a foreground service counts), 4 = throttled with screen off.
  final int locationMode;

  /// Roamly is exempt from battery optimisation ("nicht eingeschränkt").
  final bool unrestricted;

  /// The battery saver stops or throttles GPS as soon as the screen goes off.
  bool get gpsStopsWithScreenOff => powerSave && const {1, 2, 4}.contains(locationMode);
}

/// Battery saver / battery optimisation / screen control (Android only, no-ops elsewhere).
class PowerService {
  static const _ch = MethodChannel('com.roamly/power');
  bool get _android => defaultTargetPlatform == TargetPlatform.android && !kIsWeb;

  Future<PowerStatus> status() async {
    if (!_android) return const PowerStatus();
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('status');
      return PowerStatus(
        powerSave: m?['powerSave'] == true,
        locationMode: (m?['locationMode'] as int?) ?? 0,
        unrestricted: m?['unrestricted'] != false,
      );
    } catch (_) {
      return const PowerStatus();
    }
  }

  /// Opens the system dialog "Akkunutzung nicht einschränken?" if Roamly is still restricted.
  Future<void> requestUnrestricted() async {
    if (!_android) return;
    try {
      await _ch.invokeMethod('requestUnrestricted');
    } catch (_) {}
  }

  Future<void> keepScreenOn(bool on) async {
    if (!_android) return;
    try {
      await _ch.invokeMethod('keepScreenOn', {'on': on});
    } catch (_) {}
  }

  /// Lowest brightness for this window (pocket mode) or back to the system setting.
  Future<void> dim(bool on) async {
    if (!_android) return;
    try {
      await _ch.invokeMethod('dim', {'on': on});
    } catch (_) {}
  }
}
