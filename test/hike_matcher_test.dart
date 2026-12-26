import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/features/partner/hike_matcher.dart';
import 'package:roamly/features/partner/sync_models.dart';

/// A walk east from Tonndorf at ~4 km/h, one point every 30 s; [northM] shifts the line, [jitterM] adds noise.
TrackSummary walk(String id, DateTime start, Duration length, {double northM = 0, double jitterM = 0, int seed = 1}) {
  final rnd = math.Random(seed);
  final pts = <TimedPoint>[];
  for (var s = 0; s <= length.inSeconds; s += 30) {
    final metres = s * 1.1;
    final j = jitterM == 0 ? 0.0 : (rnd.nextDouble() - 0.5) * 2 * jitterM;
    pts.add(
      TimedPoint(
        start.add(Duration(seconds: s)),
        50.894 + (northM + j) / 111320,
        11.21 + metres / (111320 * math.cos(50.894 * math.pi / 180)),
      ),
    );
  }
  return TrackSummary(
    id: id,
    name: id,
    startedAt: start,
    endedAt: start.add(length),
    updatedAt: start.add(length),
    points: pts,
  );
}

PhotoMeta photo(String id, DateTime t, {double? lat, double? lon, String? trackId}) =>
    PhotoMeta(id: id, takenAt: t, updatedAt: t, lat: lat, lon: lon, trackId: trackId);

void main() {
  const m = HikeMatcher();
  final t0 = DateTime(2026, 12, 26, 15, 22);

  test('same route at the same time with GPS noise is one hike', () {
    final a = walk('a', t0, const Duration(minutes: 43), jitterM: 15, seed: 1);
    final b = walk('b', t0.add(const Duration(minutes: 1)), const Duration(minutes: 40), jitterM: 15, seed: 2);
    final r = m.find(mine: [a], theirs: [b], theirPhotos: const []);
    expect(r, hasLength(1));
    expect(r.single.theirs!.id, 'b');
    expect(r.single.score, greaterThan(0.9));
    expect(r.single.hikeId, 'a', reason: 'smaller id, the same on both phones');
    // symmetric
    final back = m.find(mine: [b], theirs: [a], theirPhotos: const []);
    expect(back.single.hikeId, 'a');
  });

  test('walking side by side 30 m apart still counts', () {
    final r = m.find(
      mine: [walk('a', t0, const Duration(minutes: 30))],
      theirs: [walk('b', t0, const Duration(minutes: 30), northM: 30)],
      theirPhotos: const [],
    );
    expect(r, hasLength(1));
  });

  test('same route on another day is not a shared hike', () {
    final r = m.find(
      mine: [walk('a', t0, const Duration(minutes: 40))],
      theirs: [walk('b', t0.add(const Duration(days: 1)), const Duration(minutes: 40))],
      theirPhotos: const [],
    );
    expect(r, isEmpty);
  });

  test('same time but 2 km apart is not a shared hike', () {
    final r = m.find(
      mine: [walk('a', t0, const Duration(minutes: 40))],
      theirs: [walk('b', t0, const Duration(minutes: 40), northM: 2000)],
      theirPhotos: const [],
    );
    expect(r, isEmpty);
  });

  test('partner joined for the second half only', () {
    final a = walk('a', t0, const Duration(minutes: 60));
    final full = a.points;
    final half = TrackSummary(
      id: 'b',
      name: 'b',
      startedAt: full[60].time,
      endedAt: full.last.time,
      updatedAt: full.last.time,
      points: full.sublist(60),
    );
    expect(m.find(mine: [a], theirs: [half], theirPhotos: const []), hasLength(1));
  });

  test('partner photos: attached to the matched track, or loose ones taken along my line', () {
    final a = walk('a', t0, const Duration(minutes: 40));
    final b = walk('b', t0, const Duration(minutes: 40), seed: 3);
    final onLine = a.points[20];
    final photos = [
      photo('p1', t0.add(const Duration(minutes: 5)), trackId: 'b'),
      photo('p2', onLine.time, lat: onLine.lat + 0.0003, lon: onLine.lon), // ~33 m off, no track
      photo('p3', onLine.time), // no GPS: time decides
      photo('far', onLine.time, lat: onLine.lat + 0.02, lon: onLine.lon), // 2 km away
      photo('late', t0.add(const Duration(hours: 3)), lat: onLine.lat, lon: onLine.lon), // after the hike
    ];
    final r = m.find(mine: [a], theirs: [b], theirPhotos: photos);
    expect(r.single.photos.map((p) => p.id), unorderedEquals(['p1', 'p2', 'p3']));
  });

  test('photo-only: partner did not record, but took photos on my hike', () {
    final a = walk('a', t0, const Duration(minutes: 40));
    final p = a.points[10];
    final r = m.find(
      mine: [a],
      theirs: const [],
      theirPhotos: [photo('p', p.time, lat: p.lat, lon: p.lon)],
    );
    expect(r.single.theirs, isNull);
    expect(r.single.photos.single.id, 'p');
    expect(r.single.hikeId, 'a');
    expect(r.single.key('anna'), 'anna|a|photos');
  });

  test('deleted tracks and photos are ignored', () {
    final a = walk('a', t0, const Duration(minutes: 40));
    final b = walk('b', t0, const Duration(minutes: 40));
    final gone = TrackSummary(
      id: b.id,
      name: b.name,
      startedAt: b.startedAt,
      endedAt: b.endedAt,
      updatedAt: b.updatedAt,
      deletedAt: t0,
      points: b.points,
    );
    expect(m.find(mine: [a], theirs: [gone], theirPhotos: const []), isEmpty);
  });

  test('summary json round trip keeps what matching needs', () {
    final a = walk('a', t0, const Duration(minutes: 10));
    final back = TrackSummary.fromJson(a.toJson());
    expect(back.points.length, a.points.length);
    expect(back.points.first.time, a.points.first.time);
    expect(back.points.last.lat, closeTo(a.points.last.lat, 1e-5));
    expect(m.together(a, back), 1.0);
  });
}
