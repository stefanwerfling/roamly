import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/services/identity_service.dart';
import 'package:roamly/services/lan/lan_crypto.dart';

void main() {
  late Identity a, b;

  setUp(() async {
    a = await IdentityService(MemorySecretStore()).load();
    b = await IdentityService(MemorySecretStore()).load();
  });

  test('identity is created once and kept', () async {
    final store = MemorySecretStore();
    final first = await IdentityService(store).load();
    final again = await IdentityService(store).load();
    expect(again.userId, first.userId);
    expect(again.signPublic, first.signPublic);
    final named = await IdentityService(store).setName('Stefan ');
    expect(named.name, 'Stefan');
  });

  test('both phones derive the same pairing code and the same shared key', () async {
    final codeA = await LanCrypto.pairingCode(a.signPublic, a.boxPublic, b.signPublic, b.boxPublic);
    final codeB = await LanCrypto.pairingCode(b.signPublic, b.boxPublic, a.signPublic, a.boxPublic);
    expect(codeA, codeB);
    expect(codeA, matches(RegExp(r'^\d{6}$')));
    final kA = await LanCrypto.sharedKey(
      myBox: a.boxKeys,
      theirBoxPublic: b.boxPublic,
      myUserId: a.userId,
      theirUserId: b.userId,
    );
    final kB = await LanCrypto.sharedKey(
      myBox: b.boxKeys,
      theirBoxPublic: a.boxPublic,
      myUserId: b.userId,
      theirUserId: a.userId,
    );
    expect(await LanCrypto.exportKey(kA), await LanCrypto.exportKey(kB));
  });

  test('signatures: valid, wrong key, changed body', () async {
    final body = utf8.encode('{"x":1}');
    final sig = await LanCrypto.sign(a.signKeys, 'GET', '/v1/summaries', '1700000000', body);
    expect(await LanCrypto.verify(a.signPublic, sig, 'GET', '/v1/summaries', '1700000000', body), isTrue);
    expect(await LanCrypto.verify(b.signPublic, sig, 'GET', '/v1/summaries', '1700000000', body), isFalse);
    expect(
      await LanCrypto.verify(a.signPublic, sig, 'GET', '/v1/summaries', '1700000000', utf8.encode('{"x":2}')),
      isFalse,
    );
    expect(await LanCrypto.verify(a.signPublic, sig, 'GET', '/v1/tracks/x', '1700000000', body), isFalse);
  });

  test('encrypted stream: round trip across odd chunk boundaries, tampering is detected', () async {
    final key = await LanCrypto.sharedKey(
      myBox: a.boxKeys,
      theirBoxPublic: b.boxPublic,
      myUserId: a.userId,
      theirUserId: b.userId,
    );
    final plain = Uint8List.fromList(List.generate(2500000, (i) => i * 31 & 0xff));
    final frames = <int>[];
    for (var off = 0; off < plain.length; off += LanCrypto.chunk) {
      final end = off + LanCrypto.chunk > plain.length ? plain.length : off + LanCrypto.chunk;
      frames.addAll(await LanCrypto.encryptFrame(key, plain.sublist(off, end)));
    }
    // deliver in 7777-byte pieces
    Stream<List<int>> pieces(List<int> all) async* {
      for (var i = 0; i < all.length; i += 7777) {
        yield all.sublist(i, i + 7777 > all.length ? all.length : i + 7777);
      }
    }

    final back = BytesBuilder();
    await for (final c in LanCrypto.decryptStream(key, pieces(frames))) {
      back.add(c);
    }
    expect(back.takeBytes(), plain);

    final bad = List<int>.from(frames)..[100] ^= 1;
    expect(() => LanCrypto.decryptStream(key, pieces(bad)).toList(), throwsA(anything));
    final json = await LanCrypto.encryptJson(key, {'a': 1});
    expect(await LanCrypto.decryptJson(key, json), {'a': 1});
  });
}
