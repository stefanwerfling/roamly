import 'dart:async';

import 'package:bonsoir/bonsoir.dart';

import 'lan_protocol.dart';

/// Another Roamly phone on the local network.
class Peer {
  const Peer({
    required this.userId,
    required this.name,
    required this.fingerprint,
    required this.host,
    required this.port,
  });

  final String userId;
  final String name;
  final String fingerprint;
  final String host;
  final int port;

  @override
  bool operator ==(Object other) =>
      other is Peer && other.userId == userId && other.host == host && other.port == port && other.name == name;

  @override
  int get hashCode => Object.hash(userId, host, port, name);
}

/// Announces this phone and finds others (mDNS / DNS-SD).
abstract interface class PeerDiscovery {
  Stream<List<Peer>> get peers;
  List<Peer> get current;
  Future<void> start({required String userId, required String name, required String fingerprint, required int port});
  Future<void> stop();
}

class BonsoirPeerDiscovery implements PeerDiscovery {
  BonsoirBroadcast? _broadcast;
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _sub;
  final _controller = StreamController<List<Peer>>.broadcast();
  final _peers = <String, Peer>{}; // by service name
  String? _self;

  @override
  Stream<List<Peer>> get peers => _controller.stream;

  @override
  List<Peer> get current => _peers.values.toList();

  @override
  Future<void> start({
    required String userId,
    required String name,
    required String fingerprint,
    required int port,
  }) async {
    await stop();
    _self = userId;
    final service = BonsoirService(
      name: 'Roamly ${userId.substring(0, 8)}',
      type: lanServiceType,
      port: port,
      attributes: {
        'uid': userId,
        'name': name.isEmpty ? 'Roamly' : name,
        'fp': fingerprint,
        'v': '$lanProtocolVersion',
      },
    );
    final b = BonsoirBroadcast(service: service, printLogs: false);
    await b.initialize();
    await b.start();
    _broadcast = b;

    final d = BonsoirDiscovery(type: lanServiceType, printLogs: false);
    await d.initialize();
    _sub = d.eventStream?.listen((e) {
      switch (e) {
        case BonsoirDiscoveryServiceFoundEvent(:final service):
          service.resolve(d.serviceResolver);
        case BonsoirDiscoveryServiceResolvedEvent(:final service):
        case BonsoirDiscoveryServiceUpdatedEvent(:final service):
          _resolved(service);
        case BonsoirDiscoveryServiceLostEvent(:final service):
          if (_peers.remove(service.name) != null) _emit();
        default:
          break;
      }
    });
    await d.start();
    _discovery = d;
  }

  void _resolved(BonsoirService s) {
    final uid = s.attributes['uid'];
    final host = s.hostAddresses.where((a) => !a.contains(':')).firstOrNull ?? s.hostAddress;
    if (uid == null || uid == _self || host == null) return;
    if (s.attributes['v'] != '$lanProtocolVersion') return;
    _peers[s.name] = Peer(
      userId: uid,
      name: s.attributes['name'] ?? 'Roamly',
      fingerprint: s.attributes['fp'] ?? '',
      host: host,
      port: s.port,
    );
    _emit();
  }

  void _emit() => _controller.add(current);

  @override
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    try {
      await _discovery?.stop();
    } catch (_) {}
    try {
      await _broadcast?.stop();
    } catch (_) {}
    _discovery = null;
    _broadcast = null;
    if (_peers.isNotEmpty) {
      _peers.clear();
      _emit();
    }
  }
}
