import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/models/syncable.dart';

/// Small key/value store for secrets (private keys, shared keys).
abstract interface class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Android Keystore / iOS Keychain backed store.
class SecureSecretStore implements SecretStore {
  const SecureSecretStore();

  static const _s = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _s.read(key: key);

  @override
  Future<void> write(String key, String value) => _s.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _s.delete(key: key);
}

/// In-memory store for tests.
class MemorySecretStore implements SecretStore {
  final _m = <String, String>{};

  @override
  Future<String?> read(String key) async => _m[key];

  @override
  Future<void> write(String key, String value) async => _m[key] = value;

  @override
  Future<void> delete(String key) async => _m.remove(key);
}

/// This device's user: id, display name and the two key pairs used for partner sync.
class Identity {
  Identity({
    required this.userId,
    required this.name,
    required this.signKeys,
    required this.boxKeys,
    required this.signPublic,
    required this.boxPublic,
  });

  final String userId;
  final String name;

  /// Ed25519: request signatures.
  final SimpleKeyPair signKeys;

  /// X25519: shared encryption key with a partner.
  final SimpleKeyPair boxKeys;

  /// base64 public keys
  final String signPublic, boxPublic;

  bool get hasName => name.trim().isNotEmpty;

  Identity withName(String n) => Identity(
    userId: userId,
    name: n,
    signKeys: signKeys,
    boxKeys: boxKeys,
    signPublic: signPublic,
    boxPublic: boxPublic,
  );
}

/// Creates the identity on first use and keeps it in the [SecretStore].
class IdentityService {
  IdentityService(this._store);

  final SecretStore _store;
  Identity? _cached;

  static const _kUser = 'roamly.userId', _kName = 'roamly.name', _kSign = 'roamly.signSeed', _kBox = 'roamly.boxSeed';

  SecretStore get store => _store;

  Future<Identity> load() async {
    final hit = _cached;
    if (hit != null) return hit;
    var userId = await _store.read(_kUser);
    var signSeed = await _store.read(_kSign);
    var boxSeed = await _store.read(_kBox);
    if (userId == null || signSeed == null || boxSeed == null) {
      userId = newId();
      signSeed = base64Encode(SecretKeyData.random(length: 32).bytes);
      boxSeed = base64Encode(SecretKeyData.random(length: 32).bytes);
      await _store.write(_kSign, signSeed);
      await _store.write(_kBox, boxSeed);
      await _store.write(_kUser, userId);
    }
    final name = await _store.read(_kName) ?? '';
    final sign = await Ed25519().newKeyPairFromSeed(base64Decode(signSeed));
    final box = await X25519().newKeyPairFromSeed(base64Decode(boxSeed));
    final signPub = base64Encode((await sign.extractPublicKey()).bytes);
    final boxPub = base64Encode((await box.extractPublicKey()).bytes);
    return _cached = Identity(
      userId: userId,
      name: name,
      signKeys: sign,
      boxKeys: box,
      signPublic: signPub,
      boxPublic: boxPub,
    );
  }

  Future<Identity> setName(String name) async {
    await _store.write(_kName, name.trim());
    final id = await load();
    return _cached = id.withName(name.trim());
  }
}
