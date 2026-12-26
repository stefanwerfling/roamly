import '../../core/geo/latlng.dart';
import 'syncable.dart';

/// A photo with its position. The image file lives in the app's documents folder ([path], [thumbPath], relative to
/// it); [remoteUrl] is reserved for a later upload.
class Photo implements Syncable {
  const Photo({
    required this.id,
    required this.path,
    required this.thumbPath,
    required this.takenAt,
    required this.createdAt,
    required this.updatedAt,
    this.lat,
    this.lon,
    this.trackId,
    this.placeId,
    this.caption,
    this.remoteUrl,
    this.ownerId,
    this.favorite = false,
    this.deletedAt,
    this.syncStatus = SyncStatus.local,
    this.remoteRevision,
  });

  @override
  final String id;
  final String path;
  final String thumbPath;
  final DateTime takenAt;
  final double? lat;
  final double? lon;
  final String? trackId;
  final String? placeId;
  final String? caption;
  final String? remoteUrl;

  /// Who took it: null = this device's user, otherwise a partner's userId.
  final String? ownerId;

  /// Marked as a favourite on this phone (personal, not sent to the partner).
  final bool favorite;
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
  String get entityType => 'photos';

  bool get isMine => ownerId == null;

  LatLng? get latLng => lat == null || lon == null ? null : LatLng(lat!, lon!);

  Photo copyWith({
    String? caption,
    double? lat,
    double? lon,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncStatus? syncStatus,
    String? remoteUrl,
    String? remoteRevision,
    bool? favorite,
  }) => Photo(
    id: id,
    path: path,
    thumbPath: thumbPath,
    takenAt: takenAt,
    lat: lat ?? this.lat,
    lon: lon ?? this.lon,
    trackId: trackId,
    placeId: placeId,
    caption: caption ?? this.caption,
    remoteUrl: remoteUrl ?? this.remoteUrl,
    ownerId: ownerId,
    favorite: favorite ?? this.favorite,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt ?? this.deletedAt,
    syncStatus: syncStatus ?? this.syncStatus,
    remoteRevision: remoteRevision ?? this.remoteRevision,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...syncFieldsToJson(this),
    'path': path,
    'thumbPath': thumbPath,
    'takenAt': takenAt.toUtc().toIso8601String(),
    'lat': lat,
    'lon': lon,
    'trackId': trackId,
    'placeId': placeId,
    'caption': caption,
    'remoteUrl': remoteUrl,
    'ownerId': ownerId,
    'favorite': favorite,
  };

  factory Photo.fromJson(Map<String, dynamic> j) => Photo(
    id: j['id'] as String,
    path: j['path'] as String,
    thumbPath: j['thumbPath'] as String,
    takenAt: parseTime(j['takenAt']),
    lat: (j['lat'] as num?)?.toDouble(),
    lon: (j['lon'] as num?)?.toDouble(),
    trackId: j['trackId'] as String?,
    placeId: j['placeId'] as String?,
    caption: j['caption'] as String?,
    remoteUrl: j['remoteUrl'] as String?,
    ownerId: j['ownerId'] as String?,
    favorite: j['favorite'] as bool? ?? false,
    createdAt: parseTime(j['createdAt']),
    updatedAt: parseTime(j['updatedAt']),
    deletedAt: parseTimeOrNull(j['deletedAt']),
    syncStatus: parseSyncStatus(j['syncStatus']),
    remoteRevision: j['remoteRevision'] as String?,
  );
}
