import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

/// Columns every synchronisable table carries (see models/syncable.dart).
mixin SyncColumns on Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  /// SyncStatus.name
  TextColumn get syncStatus => text().withDefault(const Constant('local'))();
  TextColumn get remoteRevision => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TrackRow')
class Tracks extends Table with SyncColumns {
  TextColumn get name => text()();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get endedAt => dateTime().nullable()();

  /// TrackStatus.name
  TextColumn get status => text()();
  RealColumn get distanceM => real().withDefault(const Constant(0))();
  RealColumn get ascentM => real().withDefault(const Constant(0))();
  RealColumn get descentM => real().withDefault(const Constant(0))();
  IntColumn get movingS => integer().withDefault(const Constant(0))();

  /// counted steps (schema v4)
  IntColumn get steps => integer().nullable()();
  TextColumn get placeId => text().nullable()();
  TextColumn get regionId => text().nullable()();
  TextColumn get notes => text().nullable()();

  /// null = mine, otherwise the partner's userId (schema v2)
  TextColumn get ownerId => text().nullable()();
  TextColumn get hikeId => text().nullable()();
}

@DataClassName('TrackPointRow')
class TrackPoints extends Table {
  IntColumn get rowId => integer().autoIncrement()();
  TextColumn get trackId => text().references(Tracks, #id)();
  IntColumn get seq => integer()();
  IntColumn get segment => integer().withDefault(const Constant(0))();
  RealColumn get lat => real()();
  RealColumn get lon => real()();
  RealColumn get ele => real().nullable()();
  RealColumn get accuracy => real().nullable()();
  RealColumn get speed => real().nullable()();
  DateTimeColumn get time => dateTime()();
}

@DataClassName('PhotoRow')
class Photos extends Table with SyncColumns {
  TextColumn get path => text()();
  TextColumn get thumbPath => text()();
  DateTimeColumn get takenAt => dateTime()();
  RealColumn get lat => real().nullable()();
  RealColumn get lon => real().nullable()();
  TextColumn get trackId => text().nullable()();
  TextColumn get placeId => text().nullable()();
  TextColumn get caption => text().nullable()();
  TextColumn get remoteUrl => text().nullable()();

  /// null = mine, otherwise the partner's userId (schema v2)
  TextColumn get ownerId => text().nullable()();

  /// personal favourite on this phone (schema v3)
  BoolColumn get favorite => boolean().withDefault(const Constant(false))();
}

@DataClassName('SavedPlaceRow')
class SavedPlaces extends Table with SyncColumns {
  TextColumn get placeId => text()();
  TextColumn get regionId => text()();
  TextColumn get note => text().nullable()();
  DateTimeColumn get visitedAt => dateTime().nullable()();
}

/// People this device syncs with (paired on the local network). Schema v2.
@DataClassName('ContactRow')
class Contacts extends Table with SyncColumns {
  /// The partner's userId (also the primary key [id]).
  TextColumn get name => text()();

  /// Ed25519 public key (base64) for request signatures.
  TextColumn get signKey => text()();

  /// X25519 public key (base64) for the shared encryption key.
  TextColumn get boxKey => text()();

  /// ContactRelation.name
  TextColumn get relation => text()();

  /// ContactStatus.name
  TextColumn get status => text()();
  DateTimeColumn get lastSeenAt => dateTime().nullable()();
  DateTimeColumn get lastSyncAt => dateTime().nullable()();
}

/// The user's answer to "shared hike detected": key = `contactId|myTrackId|theirTrackId-or-photoGroup`.
@DataClassName('HikeDecisionRow')
class HikeDecisions extends Table {
  TextColumn get key => text()();
  TextColumn get contactId => text()();

  /// accepted | ignored
  TextColumn get decision => text()();
  DateTimeColumn get decidedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(tables: [Tracks, TrackPoints, Photos, SavedPlaces, Contacts, HikeDecisions])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? driftDatabase(name: 'roamly'));

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement('CREATE INDEX track_points_track ON track_points (track_id, seq)');
      await customStatement('CREATE INDEX photos_track ON photos (track_id)');
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // partner sync: ownership + shared hikes
        await m.addColumn(tracks, tracks.ownerId);
        await m.addColumn(tracks, tracks.hikeId);
        await m.addColumn(photos, photos.ownerId);
        await m.createTable(contacts);
        await m.createTable(hikeDecisions);
      }
      if (from < 3) {
        await m.addColumn(photos, photos.favorite);
      }
      if (from < 4) {
        await m.addColumn(tracks, tracks.steps);
      }
    },
    beforeOpen: (details) async => customStatement('PRAGMA foreign_keys = ON'),
  );
}
