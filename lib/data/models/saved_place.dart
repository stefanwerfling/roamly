import 'syncable.dart';

/// A destination on the user's watch list ("Merkliste").
class SavedPlace implements Syncable {
  const SavedPlace({
    required this.id,
    required this.placeId,
    required this.regionId,
    required this.createdAt,
    required this.updatedAt,
    this.note,
    this.visitedAt,
    this.deletedAt,
    this.syncStatus = SyncStatus.local,
    this.remoteRevision,
  });

  @override
  final String id;
  final String placeId;
  final String regionId;
  final String? note;
  final DateTime? visitedAt;
  @override
  final DateTime createdAt;
  @override
  final DateTime updatedAt;
  @override
  final DateTime? deletedAt;
  @override
  final SyncStatus syncStatus;
  @override
  final String? remoteRevision;

  @override
  String get entityType => 'saved_places';

  @override
  Map<String, dynamic> toJson() => {
        ...syncFieldsToJson(this),
        'placeId': placeId,
        'regionId': regionId,
        'note': note,
        'visitedAt': visitedAt?.toUtc().toIso8601String(),
      };

  factory SavedPlace.fromJson(Map<String, dynamic> j) => SavedPlace(
        id: j['id'] as String,
        placeId: j['placeId'] as String,
        regionId: j['regionId'] as String,
        note: j['note'] as String?,
        visitedAt: parseTimeOrNull(j['visitedAt']),
        createdAt: parseTime(j['createdAt']),
        updatedAt: parseTime(j['updatedAt']),
        deletedAt: parseTimeOrNull(j['deletedAt']),
        syncStatus: parseSyncStatus(j['syncStatus']),
        remoteRevision: j['remoteRevision'] as String?,
      );
}
