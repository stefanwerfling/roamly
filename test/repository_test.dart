import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/data/db/database.dart';
import 'package:roamly/data/models/photo.dart';
import 'package:roamly/data/models/syncable.dart';
import 'package:roamly/data/models/track.dart';
import 'package:roamly/data/repositories/drift_repositories.dart';
import 'package:roamly/features/tracking/gpx.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Track newTrack() {
    final now = DateTime(2026, 6, 1, 9);
    return Track(id: newId(), name: 'Rennsteig Etappe 1', startedAt: now, createdAt: now, updatedAt: now);
  }

  test('tracks: save, points, active, finish, soft delete, changesSince', () async {
    final repo = DriftTrackRepository(db);
    final t = newTrack();
    final before = DateTime.now().subtract(const Duration(seconds: 1));
    await repo.save(t);
    expect((await repo.active())?.id, t.id);
    for (var i = 0; i < 3; i++) {
      await repo.addPoint(t.id, i, TrackPoint(lat: 50.9 + i * 0.001, lon: 11, time: t.startedAt.add(Duration(minutes: i)), ele: 300.0 + i));
    }
    expect((await repo.points(t.id)).map((p) => p.ele), [300, 301, 302]);

    await repo.save(t.copyWith(status: TrackStatus.finished, distanceM: 222));
    expect(await repo.active(), isNull);
    expect((await repo.byId(t.id))!.distanceM, 222);
    expect((await repo.changesSince(before)).single.id, t.id);

    await repo.delete(t.id);
    expect(await repo.watchAll().first, isEmpty);
    final deleted = await repo.byId(t.id);
    expect(deleted!.deletedAt, isNotNull, reason: 'soft delete keeps the row for sync');
    expect(deleted.syncStatus, SyncStatus.local);
  });

  test('synced records become pending on local change', () async {
    final repo = DriftTrackRepository(db);
    final t = newTrack().copyWith(syncStatus: SyncStatus.synced, remoteRevision: 'r1');
    await repo.save(t);
    expect((await repo.byId(t.id))!.syncStatus, SyncStatus.pending);
  });

  test('saved places toggle via soft delete', () async {
    final repo = DriftSavedPlaceRepository(db);
    await repo.toggle('de-th', 'wartburg');
    expect((await repo.watchAll().first).single.placeId, 'wartburg');
    await repo.toggle('de-th', 'wartburg');
    expect(await repo.watchAll().first, isEmpty);
    await repo.toggle('de-th', 'wartburg');
    expect((await repo.watchAll().first).length, 1);
    expect((await repo.changesSince(DateTime(2000))).length, 1);
  });

  test('photos per track + JSON round trip', () async {
    final repo = DriftPhotoRepository(db);
    final now = DateTime(2026, 6, 1, 10);
    final p = Photo(
      id: newId(), path: 'photos/a.jpg', thumbPath: 'photos/a_t.jpg', takenAt: now, createdAt: now, updatedAt: now,
      lat: 50.97, lon: 10.3, trackId: 'T1', caption: 'Blick zur Wartburg',
    );
    await repo.save(p);
    expect((await repo.watchForTrack('T1').first).single.caption, 'Blick zur Wartburg');
    final back = Photo.fromJson(p.toJson());
    expect(back.toJson(), p.toJson());
  });

  test('GPX export', () {
    final t = newTrack();
    final pts = [
      TrackPoint(lat: 50.1, lon: 11.1, time: t.startedAt, ele: 300),
      TrackPoint(lat: 50.2, lon: 11.2, time: t.startedAt.add(const Duration(minutes: 1))),
      TrackPoint(lat: 50.3, lon: 11.3, time: t.startedAt.add(const Duration(minutes: 9)), segment: 1),
    ];
    final gpx = Gpx.build(t, pts);
    expect('<trkseg>'.allMatches(gpx).length, 2);
    expect(gpx, contains('<trkpt lat="50.1" lon="11.1"><ele>300.0</ele>'));
    expect(gpx, contains('<name>Rennsteig Etappe 1</name>'));
  });
}
