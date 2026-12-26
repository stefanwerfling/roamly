import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../data/models/contact.dart';
import 'lan_crypto.dart';
import 'lan_protocol.dart';

/// HTTP server on the local network for the partner sync. Every request except `/v1/hello` is signed; everything a
/// paired partner gets back is encrypted with the shared key (see [LanCrypto]).
class LanServer {
  LanServer(this.host, {this.maxSkew = const Duration(minutes: 5)});

  final LanHost host;
  final Duration maxSkew;
  HttpServer? _server;
  final _seen = <String, DateTime>{};

  int? get port => _server?.port;
  bool get running => _server != null;

  Future<int> start({InternetAddress? address, int port = 0}) async {
    final s = _server ?? await HttpServer.bind(address ?? InternetAddress.anyIPv4, port);
    if (_server == null) {
      _server = s;
      s.listen(_handle, onError: (_) {});
    }
    return s.port;
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    await s?.close(force: true);
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final body = await _readBody(req);
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/v1/hello') {
        final id = await host.identity();
        return await _json(res, {
          'uid': id.userId,
          'name': id.name,
          'fp': await LanCrypto.fingerprint(id.signPublic),
          'v': lanProtocolVersion,
        });
      }

      final user = req.headers.value(LanHeaders.user);
      final time = req.headers.value(LanHeaders.time);
      final sig = req.headers.value(LanHeaders.sig);
      if (user == null || time == null || sig == null) return await _error(res, HttpStatus.unauthorized, 'unsigned');
      final t = int.tryParse(time.split(':').first);
      if (t == null || DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(t * 1000)).abs() > maxSkew) {
        return await _error(res, HttpStatus.unauthorized, 'clock');
      }
      final pathAndQuery = req.uri.hasQuery ? '$path?${req.uri.query}' : path;

      // Pairing: the requester proves it owns the signing key it sends.
      if (req.method == 'POST' && path == '/v1/pair/request') {
        final info = PairInfo.fromJson(jsonDecode(utf8.decode(body)) as Map<String, dynamic>);
        if (info.userId != user) return await _error(res, HttpStatus.badRequest, 'user');
        if (!await LanCrypto.verify(info.signKey, sig, req.method, pathAndQuery, time, body)) {
          return await _error(res, HttpStatus.unauthorized, 'signature');
        }
        if (!_fresh(sig)) return await _error(res, HttpStatus.unauthorized, 'replay');
        final known = await host.contact(user);
        if (known != null && known.status != ContactStatus.removed && known.signKey != info.signKey) {
          return await _error(res, HttpStatus.conflict, 'key changed');
        }
        final status = await host.onPairRequest(info);
        final id = await host.identity();
        return await _json(res, PairInfo.of(id, relation: info.relation, status: status.name).toJson());
      }

      final contact = await host.contact(user);
      if (contact == null || !await LanCrypto.verify(contact.signKey, sig, req.method, pathAndQuery, time, body)) {
        return await _error(res, HttpStatus.unauthorized, 'unknown');
      }
      if (!_fresh(sig)) return await _error(res, HttpStatus.unauthorized, 'replay');
      host.onContactSeen(user, req.connectionInfo?.remoteAddress ?? InternetAddress.loopbackIPv4);

      if (req.method == 'POST' && path == '/v1/pair/confirm') {
        final status = await host.onPairConfirm(user);
        return await _json(res, {'status': status?.name ?? 'unknown'});
      }
      if (req.method == 'POST' && path == '/v1/pair/remove') {
        await host.onUnpair(user);
        return await _json(res, {'status': 'removed'});
      }

      // Everything else: paired partners only, encrypted.
      if (contact.status != ContactStatus.accepted) return await _error(res, HttpStatus.forbidden, 'not paired');
      final key = await host.keyFor(user);
      if (key == null) return await _error(res, HttpStatus.forbidden, 'no key');

      if (req.method == 'GET' && path == '/v1/summaries') {
        final since =
            DateTime.tryParse(req.uri.queryParameters['since'] ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0);
        final s = await host.summaries(user, since);
        return await _bytes(res, await LanCrypto.encryptJson(key, s.toJson()));
      }
      final track = RegExp(r'^/v1/tracks/([\w-]+)$').firstMatch(path);
      if (req.method == 'GET' && track != null) {
        final t = await host.trackWithPoints(track.group(1)!);
        if (t == null) return await _error(res, HttpStatus.notFound, 'track');
        return await _bytes(res, await LanCrypto.encryptJson(key, t));
      }
      final photo = RegExp(r'^/v1/photos/([\w-]+)/(file|thumb)$').firstMatch(path);
      if (req.method == 'GET' && photo != null) {
        final f = await host.photoFile(photo.group(1)!, thumb: photo.group(2) == 'thumb');
        if (f == null || !await f.exists()) return await _error(res, HttpStatus.notFound, 'photo');
        final sha = LanCrypto.hex(await LanCrypto.sha256(await f.readAsBytes()));
        res.headers
          ..contentType = ContentType.binary
          ..set(LanHeaders.sha256, sha);
        final raf = await f.open();
        try {
          while (true) {
            final chunk = await raf.read(LanCrypto.chunk);
            if (chunk.isEmpty) break;
            res.add(await LanCrypto.encryptFrame(key, chunk));
          }
        } finally {
          await raf.close();
        }
        await res.close();
        return;
      }
      return await _error(res, HttpStatus.notFound, 'route');
    } catch (e) {
      try {
        await _error(res, HttpStatus.internalServerError, 'error');
      } catch (_) {}
    }
  }

  bool _fresh(String sig) {
    final now = DateTime.now();
    _seen.removeWhere((_, t) => now.difference(t) > maxSkew * 2);
    if (_seen.containsKey(sig)) return false;
    _seen[sig] = now;
    return true;
  }

  static Future<Uint8List> _readBody(HttpRequest req) async {
    final b = BytesBuilder(copy: false);
    var n = 0;
    await for (final part in req) {
      n += part.length;
      if (n > 4 << 20) throw const HttpException('body too large');
      b.add(part);
    }
    return b.takeBytes();
  }

  static Future<void> _json(HttpResponse res, Object json) async {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(json));
    await res.close();
  }

  static Future<void> _bytes(HttpResponse res, List<int> bytes) async {
    res.headers.contentType = ContentType.binary;
    res.add(bytes);
    await res.close();
  }

  static Future<void> _error(HttpResponse res, int status, String message) async {
    res.statusCode = status;
    await _json(res, {'error': message});
  }
}
