import 'package:drift/drift.dart';

import '../db/database.dart';
import '../models/photo.dart';
import '../models/saved_place.dart';
import '../models/syncable.dart';
import '../models/track.dart';
import 'repositories.dart';

/// Marks a local change: records that were synced become `pending`, everything else stays `local`.
SyncStatus _touched(SyncStatus s) => s == SyncStatus.synced ? SyncStatus.pending : s;

class DriftTrackRepository implements TrackRepository {
  DriftTrackRepository(this._db);

  final AppDatabase _db;

  static Track _fromRow(TrackRow r) => Track(
    id: r.id,
    name: r.name,
    startedAt: r.startedAt,
    endedAt: r.endedAt,
    status: TrackStatus.values.byName(r.status),
    distanceM: r.distanceM,
    ascentM: r.ascentM,
    descentM: r.descentM,
    movingS: r.movingS,
    placeId: r.placeId,
    regionId: r.regionId,
    notes: r.notes,
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
    deletedAt: r.deletedAt,
    syncStatus: parseSyncStatus(r.syncStatus),
    remoteRevision: r.remoteRevision,
  );

  static TrackPoint _pointFromRow(TrackPointRow r) => TrackPoint(
    lat: r.lat,
    lon: r.lon,
    time: r.time,
    ele: r.ele,
    accuracy: r.accuracy,
    speed: r.speed,
    segment: r.segment,
  );

  @override
  Stream<List<Track>> watchAll() =>
      (_db.select(_db.tracks)
            ..where((t) => t.deletedAt.isNull())
            ..orderBy([(t) => OrderingTerm.desc(t.startedAt)]))
          .watch()
          .map((rows) => rows.map(_fromRow).toList());

  @override
  Future<Track?> byId(String id) async {
    final r = await (_db.select(_db.tracks)..where((t) => t.id.equals(id))).getSingleOrNull();
    return r == null ? null : _fromRow(r);
  }

  @override
  Future<Track?> active() async {
    final r =
        await (_db.select(_db.tracks)
              ..where(
                (t) => t.deletedAt.isNull() & t.status.isIn([TrackStatus.recording.name, TrackStatus.paused.name]),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.startedAt)])
              ..limit(1))
            .getSingleOrNull();
    return r == null ? null : _fromRow(r);
  }

  @override
  Future<void> save(Track t) => _db
      .into(_db.tracks)
      .insertOnConflictUpdate(
        TracksCompanion.insert(
          id: t.id,
          name: t.name,
          startedAt: t.startedAt,
          endedAt: Value(t.endedAt),
          status: t.status.name,
          distanceM: Value(t.distanceM),
          ascentM: Value(t.ascentM),
          descentM: Value(t.descentM),
          movingS: Value(t.movingS),
          placeId: Value(t.placeId),
          regionId: Value(t.regionId),
          notes: Value(t.notes),
          createdAt: t.createdAt,
          updatedAt: DateTime.now(),
          deletedAt: Value(t.deletedAt),
          syncStatus: Value(_touched(t.syncStatus).name),
          remoteRevision: Value(t.remoteRevision),
        ),
      );

  @override
  Future<void> delete(String id) async {
    final t = await byId(id);
    if (t == null) return;
    await save(t.copyWith(deletedAt: DateTime.now()));
  }

  @override
  Future<void> addPoint(String trackId, int seq, TrackPoint p) => _db
      .into(_db.trackPoints)
      .insert(
        TrackPointsCompanion.insert(
          trackId: trackId,
          seq: seq,
          segment: Value(p.segment),
          lat: p.lat,
          lon: p.lon,
          ele: Value(p.ele),
          accuracy: Value(p.accuracy),
          speed: Value(p.speed),
          time: p.time,
        ),
      );

  SimpleSelectStatement<$TrackPointsTable, TrackPointRow> _pointsQuery(String trackId) => _db.select(_db.trackPoints)
    ..where((p) => p.trackId.equals(trackId))
    ..orderBy([(p) => OrderingTerm.asc(p.seq)]);

  @override
  Future<List<TrackPoint>> points(String trackId) async =>
      (await _pointsQuery(trackId).get()).map(_pointFromRow).toList();

  @override
  Stream<List<TrackPoint>> watchPoints(String trackId) =>
      _pointsQuery(trackId).watch().map((rows) => rows.map(_pointFromRow).toList());

  @override
  Future<List<Track>> changesSince(DateTime since) async =>
      (await (_db.select(_db.tracks)..where((t) => t.updatedAt.isBiggerThanValue(since))).get()).map(_fromRow).toList();
}

class DriftPhotoRepository implements PhotoRepository {
  DriftPhotoRepository(this._db);

  final AppDatabase _db;

  static Photo _fromRow(PhotoRow r) => Photo(
    id: r.id,
    path: r.path,
    thumbPath: r.thumbPath,
    takenAt: r.takenAt,
    lat: r.lat,
    lon: r.lon,
    trackId: r.trackId,
    placeId: r.placeId,
    caption: r.caption,
    remoteUrl: r.remoteUrl,
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
    deletedAt: r.deletedAt,
    syncStatus: parseSyncStatus(r.syncStatus),
    remoteRevision: r.remoteRevision,
  );

  @override
  Stream<List<Photo>> watchAll() =>
      (_db.select(_db.photos)
            ..where((p) => p.deletedAt.isNull())
            ..orderBy([(p) => OrderingTerm.desc(p.takenAt)]))
          .watch()
          .map((rows) => rows.map(_fromRow).toList());

  @override
  Stream<List<Photo>> watchForTrack(String trackId) =>
      (_db.select(_db.photos)
            ..where((p) => p.deletedAt.isNull() & p.trackId.equals(trackId))
            ..orderBy([(p) => OrderingTerm.asc(p.takenAt)]))
          .watch()
          .map((rows) => rows.map(_fromRow).toList());

  @override
  Future<void> save(Photo p) => _db
      .into(_db.photos)
      .insertOnConflictUpdate(
        PhotosCompanion.insert(
          id: p.id,
          path: p.path,
          thumbPath: p.thumbPath,
          takenAt: p.takenAt,
          lat: Value(p.lat),
          lon: Value(p.lon),
          trackId: Value(p.trackId),
          placeId: Value(p.placeId),
          caption: Value(p.caption),
          remoteUrl: Value(p.remoteUrl),
          createdAt: p.createdAt,
          updatedAt: DateTime.now(),
          deletedAt: Value(p.deletedAt),
          syncStatus: Value(_touched(p.syncStatus).name),
          remoteRevision: Value(p.remoteRevision),
        ),
      );

  @override
  Future<void> delete(String id) async {
    final r = await (_db.select(_db.photos)..where((p) => p.id.equals(id))).getSingleOrNull();
    if (r == null) return;
    await save(_fromRow(r).copyWith(deletedAt: DateTime.now()));
  }

  @override
  Future<List<Photo>> changesSince(DateTime since) async =>
      (await (_db.select(_db.photos)..where((p) => p.updatedAt.isBiggerThanValue(since))).get()).map(_fromRow).toList();
}

class DriftSavedPlaceRepository implements SavedPlaceRepository {
  DriftSavedPlaceRepository(this._db);

  final AppDatabase _db;

  static SavedPlace _fromRow(SavedPlaceRow r) => SavedPlace(
    id: r.id,
    placeId: r.placeId,
    regionId: r.regionId,
    note: r.note,
    visitedAt: r.visitedAt,
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
    deletedAt: r.deletedAt,
    syncStatus: parseSyncStatus(r.syncStatus),
    remoteRevision: r.remoteRevision,
  );

  @override
  Stream<List<SavedPlace>> watchAll() =>
      (_db.select(_db.savedPlaces)
            ..where((s) => s.deletedAt.isNull())
            ..orderBy([(s) => OrderingTerm.desc(s.createdAt)]))
          .watch()
          .map((rows) => rows.map(_fromRow).toList());

  @override
  Future<void> toggle(String regionId, String placeId) async {
    final existing =
        await (_db.select(_db.savedPlaces)
              ..where((s) => s.placeId.equals(placeId) & s.regionId.equals(regionId))
              ..limit(1))
            .getSingleOrNull();
    final now = DateTime.now();
    if (existing == null) {
      await _db
          .into(_db.savedPlaces)
          .insert(
            SavedPlacesCompanion.insert(
              id: newId(),
              placeId: placeId,
              regionId: regionId,
              createdAt: now,
              updatedAt: now,
            ),
          );
      return;
    }
    // Soft delete / restore, so the change can be synced later.
    await (_db.update(_db.savedPlaces)..where((s) => s.id.equals(existing.id))).write(
      SavedPlacesCompanion(
        deletedAt: Value(existing.deletedAt == null ? now : null),
        updatedAt: Value(now),
        syncStatus: Value(_touched(parseSyncStatus(existing.syncStatus)).name),
      ),
    );
  }

  @override
  Future<List<SavedPlace>> changesSince(DateTime since) async => (await (_db.select(
    _db.savedPlaces,
  )..where((s) => s.updatedAt.isBiggerThanValue(since))).get()).map(_fromRow).toList();
}
