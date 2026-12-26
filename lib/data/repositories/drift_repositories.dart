import 'package:drift/drift.dart';

import '../db/database.dart';
import '../models/contact.dart';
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
    steps: r.steps,
    placeId: r.placeId,
    regionId: r.regionId,
    notes: r.notes,
    ownerId: r.ownerId,
    hikeId: r.hikeId,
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
  Future<void> save(Track t) => _upsert(t, updatedAt: DateTime.now(), syncStatus: _touched(t.syncStatus));

  Future<void> _upsert(Track t, {required DateTime updatedAt, required SyncStatus syncStatus}) => _db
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
          steps: Value(t.steps),
          placeId: Value(t.placeId),
          regionId: Value(t.regionId),
          notes: Value(t.notes),
          ownerId: Value(t.ownerId),
          hikeId: Value(t.hikeId),
          createdAt: t.createdAt,
          updatedAt: updatedAt,
          deletedAt: Value(t.deletedAt),
          syncStatus: Value(syncStatus.name),
          remoteRevision: Value(t.remoteRevision),
        ),
      );

  @override
  Future<void> saveRemote(Track t, List<TrackPoint>? points) => _db.transaction(() async {
    // keep the owner's updatedAt: it is the version used to detect later changes
    await _upsert(t, updatedAt: t.updatedAt, syncStatus: SyncStatus.synced);
    if (points == null) return;
    await (_db.delete(_db.trackPoints)..where((p) => p.trackId.equals(t.id))).go();
    await _db.batch((b) {
      for (var i = 0; i < points.length; i++) {
        final p = points[i];
        b.insert(
          _db.trackPoints,
          TrackPointsCompanion.insert(
            trackId: t.id,
            seq: i,
            segment: Value(p.segment),
            lat: p.lat,
            lon: p.lon,
            ele: Value(p.ele),
            accuracy: Value(p.accuracy),
            speed: Value(p.speed),
            time: p.time,
          ),
        );
      }
    });
  });

  @override
  Future<void> setHike(String trackId, String hikeId) async {
    // a link, not a content change: don't bump updatedAt
    await (_db.update(_db.tracks)..where((t) => t.id.equals(trackId))).write(TracksCompanion(hikeId: Value(hikeId)));
  }

  @override
  Future<List<Track>> all({bool includeDeleted = false}) async {
    final q = _db.select(_db.tracks)..orderBy([(t) => OrderingTerm.desc(t.startedAt)]);
    if (!includeDeleted) q.where((t) => t.deletedAt.isNull());
    return (await q.get()).map(_fromRow).toList();
  }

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
    ownerId: r.ownerId,
    favorite: r.favorite,
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
    deletedAt: r.deletedAt,
    syncStatus: parseSyncStatus(r.syncStatus),
    remoteRevision: r.remoteRevision,
  );

  @override
  Future<void> setFavorite(String id, bool favorite) => (_db.update(
    _db.photos,
  )..where((p) => p.id.equals(id))).write(PhotosCompanion(favorite: Value(favorite)));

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
  Future<void> save(Photo p) => _upsert(p, updatedAt: DateTime.now(), syncStatus: _touched(p.syncStatus));

  @override
  Future<void> saveRemote(Photo p) => _upsert(p, updatedAt: p.updatedAt, syncStatus: SyncStatus.synced);

  @override
  Future<Photo?> byId(String id) async {
    final r = await (_db.select(_db.photos)..where((p) => p.id.equals(id))).getSingleOrNull();
    return r == null ? null : _fromRow(r);
  }

  @override
  Future<List<Photo>> all({bool includeDeleted = false}) async {
    final q = _db.select(_db.photos)..orderBy([(p) => OrderingTerm.asc(p.takenAt)]);
    if (!includeDeleted) q.where((p) => p.deletedAt.isNull());
    return (await q.get()).map(_fromRow).toList();
  }

  Future<void> _upsert(Photo p, {required DateTime updatedAt, required SyncStatus syncStatus}) => _db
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
          ownerId: Value(p.ownerId),
          favorite: Value(p.favorite),
          createdAt: p.createdAt,
          updatedAt: updatedAt,
          deletedAt: Value(p.deletedAt),
          syncStatus: Value(syncStatus.name),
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

class DriftContactRepository implements ContactRepository {
  DriftContactRepository(this._db);

  final AppDatabase _db;

  static Contact _fromRow(ContactRow r) => Contact(
    id: r.id,
    name: r.name,
    signKey: r.signKey,
    boxKey: r.boxKey,
    relation: ContactRelation.values.byName(r.relation),
    status: ContactStatus.values.byName(r.status),
    lastSeenAt: r.lastSeenAt,
    lastSyncAt: r.lastSyncAt,
    createdAt: r.createdAt,
    updatedAt: r.updatedAt,
    deletedAt: r.deletedAt,
    syncStatus: parseSyncStatus(r.syncStatus),
    remoteRevision: r.remoteRevision,
  );

  SimpleSelectStatement<$ContactsTable, ContactRow> get _query =>
      _db.select(_db.contacts)..orderBy([(c) => OrderingTerm.asc(c.createdAt)]);

  @override
  Stream<List<Contact>> watchAll() => _query.watch().map((rows) => rows.map(_fromRow).toList());

  @override
  Future<List<Contact>> all() async => (await _query.get()).map(_fromRow).toList();

  @override
  Future<Contact?> byId(String userId) async {
    final r = await (_db.select(_db.contacts)..where((c) => c.id.equals(userId))).getSingleOrNull();
    return r == null ? null : _fromRow(r);
  }

  @override
  Future<void> save(Contact c) => _db
      .into(_db.contacts)
      .insertOnConflictUpdate(
        ContactsCompanion.insert(
          id: c.id,
          name: c.name,
          signKey: c.signKey,
          boxKey: c.boxKey,
          relation: c.relation.name,
          status: c.status.name,
          lastSeenAt: Value(c.lastSeenAt),
          lastSyncAt: Value(c.lastSyncAt),
          createdAt: c.createdAt,
          updatedAt: DateTime.now(),
          deletedAt: Value(c.deletedAt),
          syncStatus: Value(c.syncStatus.name),
          remoteRevision: Value(c.remoteRevision),
        ),
      );

  @override
  Future<String?> decision(String key) async =>
      (await (_db.select(_db.hikeDecisions)..where((d) => d.key.equals(key))).getSingleOrNull())?.decision;

  @override
  Future<void> decide(String key, String contactId, bool accepted) => _db
      .into(_db.hikeDecisions)
      .insertOnConflictUpdate(
        HikeDecisionsCompanion.insert(
          key: key,
          contactId: contactId,
          decision: accepted ? 'accepted' : 'ignored',
          decidedAt: DateTime.now(),
        ),
      );
}
