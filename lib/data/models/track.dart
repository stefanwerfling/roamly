import '../../core/geo/latlng.dart';
import 'syncable.dart';

enum TrackStatus { recording, paused, finished }

class TrackPoint {
  const TrackPoint({
    required this.lat,
    required this.lon,
    required this.time,
    this.ele,
    this.accuracy,
    this.speed,
    this.segment = 0,
  });

  final double lat;
  final double lon;
  final DateTime time;
  final double? ele;
  final double? accuracy;

  /// m/s
  final double? speed;

  /// Pausing starts a new segment; distance is not counted across segments.
  final int segment;

  LatLng get latLng => LatLng(lat, lon);

  Map<String, dynamic> toJson() => {
    'lat': lat,
    'lon': lon,
    't': time.toUtc().toIso8601String(),
    if (ele != null) 'ele': ele,
    if (accuracy != null) 'acc': accuracy,
    if (speed != null) 'spd': speed,
    'seg': segment,
  };

  factory TrackPoint.fromJson(Map<String, dynamic> j) => TrackPoint(
    lat: (j['lat'] as num).toDouble(),
    lon: (j['lon'] as num).toDouble(),
    time: parseTime(j['t']),
    ele: (j['ele'] as num?)?.toDouble(),
    accuracy: (j['acc'] as num?)?.toDouble(),
    speed: (j['spd'] as num?)?.toDouble(),
    segment: (j['seg'] as num?)?.toInt() ?? 0,
  );
}

/// A recorded hike. The points are stored separately (they are part of the track for sync purposes).
class Track implements Syncable {
  const Track({
    required this.id,
    required this.name,
    required this.startedAt,
    required this.createdAt,
    required this.updatedAt,
    this.endedAt,
    this.status = TrackStatus.recording,
    this.distanceM = 0,
    this.ascentM = 0,
    this.descentM = 0,
    this.movingS = 0,
    this.steps,
    this.placeId,
    this.regionId,
    this.notes,
    this.ownerId,
    this.hikeId,
    this.deletedAt,
    this.syncStatus = SyncStatus.local,
    this.remoteRevision,
  });

  @override
  final String id;
  final String name;
  final DateTime startedAt;
  final DateTime? endedAt;
  final TrackStatus status;
  final double distanceM;
  final double ascentM;
  final double descentM;

  /// Recorded time without pauses, in seconds.
  final int movingS;

  /// Steps counted by the phone's step sensor while recording (null = not counted, e.g. older hikes).
  final int? steps;

  /// Destination this hike belongs to (Place.id), if started from one.
  final String? placeId;
  final String? regionId;
  final String? notes;

  /// Who recorded it: null = this device's user, otherwise a partner's userId (then it is a read-only copy).
  final String? ownerId;

  /// Links the tracks of a hike done together (same value on both phones).
  final String? hikeId;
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
  String get entityType => 'tracks';

  bool get isActive => status != TrackStatus.finished;

  bool get isMine => ownerId == null;

  Track copyWith({
    String? name,
    DateTime? endedAt,
    TrackStatus? status,
    double? distanceM,
    double? ascentM,
    double? descentM,
    int? movingS,
    int? steps,
    String? notes,
    String? hikeId,
    DateTime? updatedAt,
    DateTime? deletedAt,
    SyncStatus? syncStatus,
    String? remoteRevision,
  }) => Track(
    id: id,
    name: name ?? this.name,
    startedAt: startedAt,
    endedAt: endedAt ?? this.endedAt,
    status: status ?? this.status,
    distanceM: distanceM ?? this.distanceM,
    ascentM: ascentM ?? this.ascentM,
    descentM: descentM ?? this.descentM,
    movingS: movingS ?? this.movingS,
    steps: steps ?? this.steps,
    placeId: placeId,
    regionId: regionId,
    notes: notes ?? this.notes,
    ownerId: ownerId,
    hikeId: hikeId ?? this.hikeId,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt ?? this.deletedAt,
    syncStatus: syncStatus ?? this.syncStatus,
    remoteRevision: remoteRevision ?? this.remoteRevision,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...syncFieldsToJson(this),
    'name': name,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'endedAt': endedAt?.toUtc().toIso8601String(),
    'status': status.name,
    'distanceM': distanceM,
    'ascentM': ascentM,
    'descentM': descentM,
    'movingS': movingS,
    'steps': steps,
    'placeId': placeId,
    'regionId': regionId,
    'notes': notes,
    'ownerId': ownerId,
    'hikeId': hikeId,
  };

  factory Track.fromJson(Map<String, dynamic> j) => Track(
    id: j['id'] as String,
    name: j['name'] as String,
    startedAt: parseTime(j['startedAt']),
    endedAt: parseTimeOrNull(j['endedAt']),
    status: TrackStatus.values.byName(j['status'] as String),
    distanceM: (j['distanceM'] as num).toDouble(),
    ascentM: (j['ascentM'] as num).toDouble(),
    descentM: (j['descentM'] as num?)?.toDouble() ?? 0,
    movingS: (j['movingS'] as num).toInt(),
    steps: (j['steps'] as num?)?.toInt(),
    placeId: j['placeId'] as String?,
    regionId: j['regionId'] as String?,
    notes: j['notes'] as String?,
    ownerId: j['ownerId'] as String?,
    hikeId: j['hikeId'] as String?,
    createdAt: parseTime(j['createdAt']),
    updatedAt: parseTime(j['updatedAt']),
    deletedAt: parseTimeOrNull(j['deletedAt']),
    syncStatus: parseSyncStatus(j['syncStatus']),
    remoteRevision: j['remoteRevision'] as String?,
  );
}
