import 'syncable.dart';

enum ContactRelation {
  partner,
  friend;

  String get label => this == partner ? 'Partner' : 'Freund';
}

enum ContactStatus {
  /// I asked, waiting for the other side.
  outgoing,

  /// The other side asked, waiting for me.
  incoming,

  /// Both accepted: hikes are synced.
  accepted,

  /// Removed by me; kept so the shared hikes still show a name.
  removed,
}

/// Someone this device is paired with on the local network. [id] is the other user's userId.
class Contact implements Syncable {
  const Contact({
    required this.id,
    required this.name,
    required this.signKey,
    required this.boxKey,
    required this.relation,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.lastSeenAt,
    this.lastSyncAt,
    this.deletedAt,
    this.syncStatus = SyncStatus.local,
    this.remoteRevision,
  });

  @override
  final String id;
  final String name;

  /// Ed25519 public key (base64).
  final String signKey;

  /// X25519 public key (base64).
  final String boxKey;
  final ContactRelation relation;
  final ContactStatus status;
  final DateTime? lastSeenAt;
  final DateTime? lastSyncAt;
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
  String get entityType => 'contacts';

  bool get accepted => status == ContactStatus.accepted;

  /// First letter for avatars and photo badges.
  String get initial => name.isEmpty ? '?' : name.characters.first.toUpperCase();

  Contact copyWith({
    String? name,
    ContactRelation? relation,
    ContactStatus? status,
    DateTime? lastSeenAt,
    DateTime? lastSyncAt,
    DateTime? updatedAt,
  }) => Contact(
    id: id,
    name: name ?? this.name,
    signKey: signKey,
    boxKey: boxKey,
    relation: relation ?? this.relation,
    status: status ?? this.status,
    lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    deletedAt: deletedAt,
    syncStatus: syncStatus,
    remoteRevision: remoteRevision,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...syncFieldsToJson(this),
    'name': name,
    'signKey': signKey,
    'boxKey': boxKey,
    'relation': relation.name,
    'status': status.name,
    'lastSeenAt': lastSeenAt?.toUtc().toIso8601String(),
    'lastSyncAt': lastSyncAt?.toUtc().toIso8601String(),
  };
}

extension on String {
  Iterable<String> get characters => runes.map(String.fromCharCode);
}
