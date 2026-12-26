import 'dart:io';

import 'package:cryptography/cryptography.dart';

import '../../data/models/contact.dart';
import '../../features/partner/sync_models.dart';
import '../identity_service.dart';

const lanProtocolVersion = 1;
const lanServiceType = '_roamly._tcp';

/// Header names of signed requests.
abstract final class LanHeaders {
  static const user = 'x-roamly-user';
  static const time = 'x-roamly-time';
  static const sig = 'x-roamly-sig';
  static const sha256 = 'x-roamly-sha256';
}

/// Who is asking to pair (body of `POST /v1/pair/request`, and its answer).
class PairInfo {
  const PairInfo({
    required this.userId,
    required this.name,
    required this.signKey,
    required this.boxKey,
    this.relation = ContactRelation.partner,
    this.status,
  });

  final String userId;
  final String name;
  final String signKey;
  final String boxKey;
  final ContactRelation relation;

  /// In answers: the status on the answering side (incoming, accepted …).
  final String? status;

  factory PairInfo.of(Identity id, {ContactRelation relation = ContactRelation.partner, String? status}) => PairInfo(
    userId: id.userId,
    name: id.name,
    signKey: id.signPublic,
    boxKey: id.boxPublic,
    relation: relation,
    status: status,
  );

  Map<String, dynamic> toJson() => {
    'uid': userId,
    'name': name,
    'signKey': signKey,
    'boxKey': boxKey,
    'relation': relation.name,
    'status': ?status,
  };

  factory PairInfo.fromJson(Map<String, dynamic> j) => PairInfo(
    userId: j['uid'] as String,
    name: j['name'] as String? ?? '',
    signKey: j['signKey'] as String,
    boxKey: j['boxKey'] as String,
    relation: ContactRelation.values.asNameMap()[j['relation']] ?? ContactRelation.partner,
    status: j['status'] as String?,
  );
}

/// What the local server needs from the app. Implemented by the partner sync service.
abstract interface class LanHost {
  Future<Identity> identity();
  Future<Contact?> contact(String userId);
  Future<SecretKey?> keyFor(String userId);

  /// Someone asks to pair; returns the resulting status on this side.
  Future<ContactStatus> onPairRequest(PairInfo from);

  /// A known contact says they accepted; returns this side's status.
  Future<ContactStatus?> onPairConfirm(String userId);

  /// The contact removed us.
  Future<void> onUnpair(String userId);

  /// A paired contact reached us (also a hint to sync back).
  void onContactSeen(String userId, InternetAddress address);

  Future<Summaries> summaries(String userId, DateTime since);

  /// Own track with its points (`{track, points}`), or null if unknown / not mine / deleted.
  Future<Map<String, dynamic>?> trackWithPoints(String id);

  /// Own photo file (original or thumbnail), or null.
  Future<File?> photoFile(String id, {required bool thumb});
}
