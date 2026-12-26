import 'package:uuid/uuid.dart';

/// Where a record stands relative to a (future) remote backend.
enum SyncStatus {
  /// Created/changed locally, never offered for upload (default while sync is off).
  local,

  /// Changed locally since the last successful push.
  pending,

  /// Matches the remote revision.
  synced,

  /// Changed on both sides; needs resolution.
  conflict,
}

const _uuid = Uuid();

/// Client-generated ids, so records can be created offline and merged later without collisions.
String newId() => _uuid.v4();

/// Common fields of every record that can later be synchronised. Deletions are soft (`deletedAt`) so they can be
/// propagated; `updatedAt` drives `changesSince`.
abstract interface class Syncable {
  String get id;
  DateTime get createdAt;
  DateTime get updatedAt;
  DateTime? get deletedAt;
  SyncStatus get syncStatus;

  /// Revision token of the backend (ETag, version number …), null until first synced.
  String? get remoteRevision;

  /// Name of the entity in the sync API (`tracks`, `photos`, …).
  String get entityType;

  Map<String, dynamic> toJson();
}

/// JSON helpers shared by the models.
Map<String, dynamic> syncFieldsToJson(Syncable s) => {
      'id': s.id,
      'createdAt': s.createdAt.toUtc().toIso8601String(),
      'updatedAt': s.updatedAt.toUtc().toIso8601String(),
      'deletedAt': s.deletedAt?.toUtc().toIso8601String(),
      'syncStatus': s.syncStatus.name,
      'remoteRevision': s.remoteRevision,
    };

DateTime parseTime(Object? v) => DateTime.parse(v as String).toLocal();

DateTime? parseTimeOrNull(Object? v) => v == null ? null : parseTime(v);

SyncStatus parseSyncStatus(Object? v) =>
    SyncStatus.values.firstWhere((s) => s.name == v, orElse: () => SyncStatus.local);
