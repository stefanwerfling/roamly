import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Signatures, key agreement and encryption for the partner sync.
///
/// * Every request is signed (Ed25519) over `method \n path \n time \n sha256(body)`.
/// * After pairing both sides derive the same 256-bit key: HKDF-SHA256(X25519(mine, theirs), salt = sorted user ids).
/// * Payloads are AES-256-GCM frames: `len(4, big endian) | nonce(12) | ciphertext | mac(16)`; files are sent as a
///   sequence of frames of up to [chunk] bytes, so they stream and every chunk is authenticated.
class LanCrypto {
  static final _ed = Ed25519();
  static final _x = X25519();
  static final _aes = AesGcm.with256bits();
  static final _sha = Sha256();

  static const chunk = 1 << 20;

  static Future<Uint8List> sha256(List<int> bytes) async => Uint8List.fromList((await _sha.hash(bytes)).bytes);

  static String hex(List<int> b) => b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

  /// Short, human-comparable fingerprint of a public signing key.
  static Future<String> fingerprint(String signPublic) async =>
      hex((await sha256(base64Decode(signPublic))).sublist(0, 6));

  /// 6-digit code both phones show while pairing: derived from both key sets, order-independent.
  static Future<String> pairingCode(String signA, String boxA, String signB, String boxB) async {
    final a = '$signA|$boxA', b = '$signB|$boxB';
    final joined = a.compareTo(b) < 0 ? '$a#$b' : '$b#$a';
    final h = await sha256(utf8.encode(joined));
    final n = ((h[0] << 24) | (h[1] << 16) | (h[2] << 8) | h[3]) & 0x7fffffff;
    return (n % 1000000).toString().padLeft(6, '0');
  }

  static Future<SecretKey> sharedKey({
    required SimpleKeyPair myBox,
    required String theirBoxPublic,
    required String myUserId,
    required String theirUserId,
  }) async {
    final secret = await _x.sharedSecretKey(
      keyPair: myBox,
      remotePublicKey: SimplePublicKey(base64Decode(theirBoxPublic), type: KeyPairType.x25519),
    );
    final ids = [myUserId, theirUserId]..sort();
    return Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    ).deriveKey(secretKey: secret, nonce: utf8.encode(ids.join('|')), info: utf8.encode('roamly-partner-sync-v1'));
  }

  static Future<String> exportKey(SecretKey k) async => base64Encode(await k.extractBytes());

  static SecretKey importKey(String b64) => SecretKey(base64Decode(b64));

  // ---- signatures ----

  static Future<List<int>> _signedBytes(String method, String path, String time, List<int> body) async =>
      utf8.encode('$method\n$path\n$time\n${hex(await sha256(body))}');

  static Future<String> sign(SimpleKeyPair keys, String method, String path, String time, List<int> body) async {
    final sig = await _ed.sign(await _signedBytes(method, path, time, body), keyPair: keys);
    return base64Encode(sig.bytes);
  }

  static Future<bool> verify(
    String signPublic,
    String signature,
    String method,
    String path,
    String time,
    List<int> body,
  ) async {
    try {
      return await _ed.verify(
        await _signedBytes(method, path, time, body),
        signature: Signature(
          base64Decode(signature),
          publicKey: SimplePublicKey(base64Decode(signPublic), type: KeyPairType.ed25519),
        ),
      );
    } catch (_) {
      return false;
    }
  }

  // ---- encryption ----

  static Future<Uint8List> encryptFrame(SecretKey key, List<int> plain) async {
    final box = await _aes.encrypt(plain, secretKey: key);
    final body = box.concatenation();
    final out = Uint8List(4 + body.length);
    ByteData.view(out.buffer).setUint32(0, body.length);
    out.setRange(4, out.length, body);
    return out;
  }

  static Future<Uint8List> decryptFrameBody(SecretKey key, List<int> body) async {
    final box = SecretBox.fromConcatenation(body, nonceLength: 12, macLength: 16, copy: false);
    return Uint8List.fromList(await _aes.decrypt(box, secretKey: key));
  }

  /// Decrypts a stream of frames (as produced by [encryptFrame]) back into plain chunks.
  static Stream<Uint8List> decryptStream(SecretKey key, Stream<List<int>> input) async* {
    final buf = BytesBuilder(copy: false);
    var pending = Uint8List(0);
    await for (final part in input) {
      buf.add(pending);
      buf.add(part);
      pending = buf.takeBytes();
      var off = 0;
      while (pending.length - off >= 4) {
        final len = ByteData.view(pending.buffer, pending.offsetInBytes + off, 4).getUint32(0);
        if (pending.length - off - 4 < len) break;
        yield await decryptFrameBody(key, Uint8List.sublistView(pending, off + 4, off + 4 + len));
        off += 4 + len;
      }
      pending = Uint8List.fromList(Uint8List.sublistView(pending, off));
    }
    if (pending.isNotEmpty) throw const FormatException('truncated encrypted stream');
  }

  static Future<Uint8List> encryptJson(SecretKey key, Object json) => encryptFrame(key, utf8.encode(jsonEncode(json)));

  static Future<Object?> decryptJson(SecretKey key, List<int> bytes) async {
    final chunks = await decryptStream(key, Stream.value(bytes)).toList();
    final all = BytesBuilder(copy: false);
    for (final c in chunks) {
      all.add(c);
    }
    return jsonDecode(utf8.decode(all.takeBytes()));
  }
}
