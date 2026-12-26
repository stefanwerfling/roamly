import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../app/providers.dart';
import '../../data/models/syncable.dart';
import '../../data/models/track.dart';
import '../../services/location_service.dart';
import '../../services/step_service.dart';
import 'track_stats.dart';

class TrackingState {
  const TrackingState({this.track, this.points = const [], this.resumedAt, this.lastPosition, this.restored = false});

  /// The track being recorded / paused; null when idle.
  final Track? track;
  final List<TrackPoint> points;

  /// When recording was (re)started; moving time = track.movingS + now − resumedAt.
  final DateTime? resumedAt;
  final Position? lastPosition;

  /// Recovered after an app restart (shown paused).
  final bool restored;

  bool get active => track != null;
  bool get recording => track?.status == TrackStatus.recording;
  bool get paused => track?.status == TrackStatus.paused;

  Duration get moving {
    final t = track;
    if (t == null) return Duration.zero;
    final live = resumedAt != null && recording ? DateTime.now().difference(resumedAt!) : Duration.zero;
    return Duration(seconds: t.movingS) + live;
  }
}

/// Records hikes: GPS stream → filter → DB (every point immediately) → live stats.
class TrackingController extends Notifier<TrackingState> {
  TrackStats _stats = TrackStats();
  int _seq = 0;
  int _segment = 0;
  StepTally _steps = StepTally();
  bool _counting = false;

  Future<void> _startSteps() async {
    _steps.begin();
    _counting = await ref.read(stepServiceProvider).start();
    if (_counting) _steps.update(await ref.read(stepServiceProvider).read());
  }

  Future<int?> _readSteps() async {
    if (!_counting) return state.track?.steps;
    return _steps.update(await ref.read(stepServiceProvider).read());
  }

  Future<int?> _endSteps() async {
    if (!_counting) return state.track?.steps;
    final total = _steps.update(await ref.read(stepServiceProvider).read());
    _steps.end();
    _counting = false;
    await ref.read(stepServiceProvider).stop();
    return total;
  }

  /// GPS fixes worse than this are dropped.
  static const maxAccuracyM = 30.0;

  @override
  TrackingState build() {
    Future.microtask(_restore);
    return const TrackingState();
  }

  Future<void> _restore() async {
    final repo = ref.read(trackRepositoryProvider);
    final t = await repo.active();
    if (t == null) return;
    final pts = await repo.points(t.id);
    _stats = TrackStats.of(pts);
    _seq = pts.isEmpty ? 0 : pts.length;
    _segment = pts.isEmpty ? 0 : pts.last.segment + 1;
    _steps = StepTally(t.steps ?? 0);
    final paused = t.copyWith(status: TrackStatus.paused);
    await repo.save(paused);
    state = TrackingState(track: paused, points: pts, restored: true);
  }

  /// Starts a new recording. Returns the access result so the UI can explain a denial.
  Future<LocationAccess> start({String? name, String? placeId}) async {
    if (state.active) return LocationAccess.granted;
    final loc = ref.read(locationServiceProvider);
    final access = await loc.ensureAccess();
    if (access != LocationAccess.granted) return access;
    await loc.ensureNotificationPermission();
    final now = DateTime.now();
    final region = ref.read(regionProvider).value;
    final track = Track(
      id: newId(),
      name: name ?? 'Wanderung am ${_date(now)}',
      startedAt: now,
      createdAt: now,
      updatedAt: now,
      placeId: placeId,
      regionId: region?.info.id,
    );
    await ref.read(trackRepositoryProvider).save(track);
    _stats = TrackStats();
    _seq = 0;
    _segment = 0;
    _steps = StepTally();
    state = TrackingState(track: track, resumedAt: now);
    _listen();
    await _startSteps();
    return access;
  }

  void _listen() => ref.read(locationProvider.notifier).startRecording(_onPosition);

  Future<void> _unlisten() => ref.read(locationProvider.notifier).stopRecording();

  Future<void> _onPosition(Position pos) async {
    final t = state.track;
    if (t == null || t.status != TrackStatus.recording) return;
    state = TrackingState(track: t, points: state.points, resumedAt: state.resumedAt, lastPosition: pos);
    if (pos.accuracy > maxAccuracyM) return;
    final p = TrackPoint(
      lat: pos.latitude,
      lon: pos.longitude,
      time: pos.timestamp,
      ele: pos.altitude == 0 ? null : pos.altitude,
      accuracy: pos.accuracy,
      speed: pos.speed,
      segment: _segment,
    );
    if (!_stats.add(p)) return;
    final repo = ref.read(trackRepositoryProvider);
    await repo.addPoint(t.id, _seq++, p);
    final steps = await _readSteps();
    final updated = t.copyWith(
      distanceM: _stats.distanceM,
      ascentM: _stats.ascentM,
      descentM: _stats.descentM,
      steps: steps,
    );
    // Stats are written every few points (points themselves are already safe).
    if (_seq % 5 == 0) await repo.save(updated);
    final cur = state.track;
    if (cur == null || cur.id != t.id || cur.status != TrackStatus.recording) return;
    state = TrackingState(track: updated, points: [...state.points, p], resumedAt: state.resumedAt, lastPosition: pos);
  }

  Future<void> pause() async {
    final t = state.track;
    if (t == null || !state.recording) return;
    await _unlisten();
    final steps = await _endSteps();
    final paused = t.copyWith(status: TrackStatus.paused, movingS: state.moving.inSeconds, steps: steps);
    await ref.read(trackRepositoryProvider).save(paused);
    _segment++;
    state = TrackingState(track: paused, points: state.points, lastPosition: state.lastPosition);
  }

  Future<LocationAccess> resume() async {
    final t = state.track;
    if (t == null || state.recording) return LocationAccess.granted;
    final access = await ref.read(locationServiceProvider).ensureAccess();
    if (access != LocationAccess.granted) return access;
    if (state.restored) _segment = state.points.isEmpty ? 0 : state.points.last.segment + 1;
    final rec = t.copyWith(status: TrackStatus.recording);
    await ref.read(trackRepositoryProvider).save(rec);
    state = TrackingState(
      track: rec,
      points: state.points,
      resumedAt: DateTime.now(),
      lastPosition: state.lastPosition,
    );
    _listen();
    await _startSteps();
    return access;
  }

  /// Finishes the recording. Returns the finished track, or null when fewer than two points were recorded (then it is
  /// discarded).
  Future<Track?> stop() async {
    final t = state.track;
    if (t == null) return null;
    await _unlisten();
    final steps = await _endSteps();
    final repo = ref.read(trackRepositoryProvider);
    final moving = state.moving.inSeconds;
    final empty = state.points.length < 2;
    state = const TrackingState();
    if (empty) {
      // nothing recorded: don't keep an empty hike
      await repo.delete(t.id);
      return null;
    }
    final done = t.copyWith(
      status: TrackStatus.finished,
      endedAt: DateTime.now(),
      movingS: moving,
      distanceM: _stats.distanceM,
      ascentM: _stats.ascentM,
      descentM: _stats.descentM,
      steps: steps,
    );
    await repo.save(done);
    return done;
  }

  static String _date(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
}
