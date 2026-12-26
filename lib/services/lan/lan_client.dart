import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../../features/partner/sync_models.dart';
import '../identity_service.dart';
import 'lan_crypto.dart';
import 'lan_protocol.dart';

class LanException implements Exception {
  const LanException(this.status, this.message);

  final int status;
  final String message;

  @override
  String toString() => 'LanException($status, $message)';
}

/// Talks to a partner's [LanServer]. One instance per peer address.
class LanClient {
  LanClient({
    required this.identity,
    required this.host,
    required this.port,
    this.key,
    this.timeout = const Duration(seconds: 15),
  });

  final Identity identity;
  final String host;
  final int port;

  /// Shared key with this peer (null before pairing).
  final SecretKey? key;
  final Duration timeout;
  static final _rnd = Random.secure();
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 6);

  void close() => _http.close(force: true);

  Future<HttpClientResponse> _send(String method, String pathAndQuery, [List<int> body = const []]) async {
    // "<unix seconds>:<nonce>": the nonce makes every signature unique (replay protection on the server)
    final time = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}:${_rnd.nextInt(1 << 32).toRadixString(16)}';
    final req = await _http.openUrl(method, Uri.parse('http://${_hostPart()}:$port$pathAndQuery')).timeout(timeout);
    req.headers
      ..set(LanHeaders.user, identity.userId)
      ..set(LanHeaders.time, time)
      ..set(LanHeaders.sig, await LanCrypto.sign(identity.signKeys, method, pathAndQuery, time, body));
    if (body.isNotEmpty) {
      req.headers.contentType = ContentType.json;
      req.contentLength = body.length;
      req.add(body);
    }
    final res = await req.close().timeout(timeout);
    if (res.statusCode != HttpStatus.ok) {
      final text = await utf8.decodeStream(res).timeout(timeout, onTimeout: () => '');
      String msg = text;
      try {
        msg = (jsonDecode(text) as Map<String, dynamic>)['error'] as String? ?? text;
      } catch (_) {}
      throw LanException(res.statusCode, msg);
    }
    return res;
  }

  String _hostPart() => host.contains(':') && !host.startsWith('[') ? '[$host]' : host;

  Future<Map<String, dynamic>> _plainJson(HttpClientResponse res) async =>
      jsonDecode(await utf8.decodeStream(res).timeout(timeout)) as Map<String, dynamic>;

  Future<Object?> _secretJson(HttpClientResponse res) async {
    final k = key;
    if (k == null) throw const LanException(0, 'no key');
    final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(timeout * 4);
    return LanCrypto.decryptJson(k, bytes);
  }

  Future<Map<String, dynamic>> hello() async {
    final req = await _http.getUrl(Uri.parse('http://${_hostPart()}:$port/v1/hello')).timeout(timeout);
    final res = await req.close().timeout(timeout);
    return _plainJson(res);
  }

  Future<PairInfo> pairRequest(PairInfo me) async => PairInfo.fromJson(
    await _plainJson(await _send('POST', '/v1/pair/request', utf8.encode(jsonEncode(me.toJson())))),
  );

  /// Tells the peer we accepted; returns the peer's status (accepted / outgoing / incoming / unknown).
  Future<String> pairConfirm() async => (await _plainJson(await _send('POST', '/v1/pair/confirm')))['status'] as String;

  Future<void> pairRemove() async => _plainJson(await _send('POST', '/v1/pair/remove'));

  Future<Summaries> summaries(DateTime since) async {
    final q = Uri(queryParameters: {'since': since.toUtc().toIso8601String()}).query;
    return Summaries.fromJson(await _secretJson(await _send('GET', '/v1/summaries?$q')) as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> track(String id) async =>
      await _secretJson(await _send('GET', '/v1/tracks/$id')) as Map<String, dynamic>;

  /// Downloads a photo (or its thumbnail) to [dest]; verifies the checksum, writes via a temp file.
  Future<void> downloadPhoto(String id, File dest, {required bool thumb}) async {
    final k = key;
    if (k == null) throw const LanException(0, 'no key');
    final res = await _send('GET', '/v1/photos/$id/${thumb ? 'thumb' : 'file'}');
    final expected = res.headers.value(LanHeaders.sha256);
    final tmp = File('${dest.path}.part');
    await tmp.parent.create(recursive: true);
    final sink = tmp.openWrite();
    final all = <int>[];
    try {
      await for (final chunk in LanCrypto.decryptStream(k, res.timeout(timeout))) {
        sink.add(chunk);
        all.addAll(chunk);
      }
      await sink.close();
    } catch (_) {
      await sink.close();
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    }
    final got = LanCrypto.hex(await LanCrypto.sha256(all));
    if (expected != null && got != expected) {
      await tmp.delete();
      throw const LanException(0, 'checksum');
    }
    await tmp.rename(dest.path);
  }
}
