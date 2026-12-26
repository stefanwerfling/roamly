import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// The phone's hardware step counter (Android). Cumulative since boot; the recording takes differences.
class StepService {
  static const _ch = MethodChannel('com.roamly/steps');
  bool get _android => defaultTargetPlatform == TargetPlatform.android && !kIsWeb;

  /// Asks for "Körperliche Aktivität" if needed and starts counting. False = no sensor or no permission.
  Future<bool> start() async {
    if (!_android) return false;
    try {
      var st = await Permission.activityRecognition.status;
      if (st.isDenied) st = await Permission.activityRecognition.request();
      if (!st.isGranted) return false;
      return await _ch.invokeMethod<bool>('start') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Steps since boot as last reported by the sensor, or -1 if there is no reading (yet).
  Future<int> read() async {
    if (!_android) return -1;
    try {
      return await _ch.invokeMethod<int>('read') ?? -1;
    } catch (_) {
      return -1;
    }
  }

  Future<void> stop() async {
    if (!_android) return;
    try {
      await _ch.invokeMethod('stop');
    } catch (_) {}
  }
}

/// Keeps the step count of one recording across pauses and phone restarts (the sensor restarts at 0 on boot).
class StepTally {
  StepTally([this.done = 0]);

  /// Steps of the finished parts of the recording.
  int done;
  int _base = -1;
  int _last = -1;

  /// Starts a new counting part (start / resume).
  void begin() => _base = _last = -1;

  /// Feeds a sensor reading; returns the total steps so far.
  int update(int reading) {
    if (reading < 0) return total;
    if (_base < 0) {
      _base = _last = reading;
    } else if (reading < _last) {
      // the phone was restarted: keep what was counted and continue from the new zero
      done += _last - _base;
      _base = 0;
    }
    _last = reading;
    return total;
  }

  int get total => done + (_base < 0 ? 0 : _last - _base);

  /// Ends the counting part (pause / stop); returns the total.
  int end() {
    done = total;
    _base = _last = -1;
    return done;
  }
}

/// Rough steps from the distance when nothing was counted (older hikes): ~0.72 m per step when hiking.
int estimateSteps(double distanceM) => (distanceM / 0.72).round();
