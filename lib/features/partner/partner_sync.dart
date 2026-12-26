import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../data/models/contact.dart';
import '../../data/models/photo.dart';
import '../../data/models/track.dart';
import '../../data/repositories/repositories.dart';
import '../../data/sync/sync_service.dart';
import '../../services/identity_service.dart';
import '../../services/lan/lan_client.dart';
import '../../services/lan/lan_crypto.dart';
import '../../services/lan/lan_protocol.dart';
import '../../services/lan/lan_server.dart';
import '../../services/lan/peer_discovery.dart';
import 'hike_matcher.dart';
import 'sync_models.dart';

/// A recognised shared hike waiting for the user's yes/no.
class PendingHike {
  const PendingHike({required this.contact, required this.match});

  final Contact contact;
  final HikeMatch match;

  String get key => match.key(contact.id);
}

/// Partner sync on the local network: runs the [LanServer] and [PeerDiscovery] while the app is visible, handles
/// pairing (both sides must accept) and syncs shared hikes with paired partners.
class PartnerSync extends ChangeNotifier implements LanHost, SyncService {
  PartnerSync({
    required this.identities,
    required this.contacts,
    required this.tracks,
    required this.photos,
    required this.docsDir,
    PeerDiscovery? discovery,
    this.matcher = const HikeMatcher(),
    this.firstSyncWindow = const Duration(days: 60),
    this.minSyncInterval = const Duration(minutes: 2),
    this.onPhotosImported,
  }) : discovery = discovery ?? BonsoirPeerDiscovery();

  final IdentityService identities;
  final ContactRepository contacts;
  final TrackRepository tracks;
  final PhotoRepository photos;

  /// Base folder of the relative photo paths (AppPaths.docs).
  final String docsDir;
  final PeerDiscovery discovery;
  final HikeMatcher matcher;
  final Duration firstSyncWindow;
  final Duration minSyncInterval;

  /// Called after a sync brought new photos (the app copies them into the gallery).
  final Future<void> Function()? onPhotosImported;

  late final LanServer _server = LanServer(this);
  StreamSubscription<List<Peer>>? _peerSub;
  final _keys = <String, SecretKey>{};
  final _inFlight = <String, Future<int>>{};
  final _lastAttempt = <String, DateTime>{};
  final _incoming = StreamController<Contact>.broadcast();

  bool _running = false;
  List<Peer> _peers = const [];
  List<PendingHike> _pending = const [];
  String? _progress;
  String? _lastError;
  DateTime? _lastSync;

  // ---- state for the UI ----

  bool get running => _running;

  /// Roamly phones currently visible on the network.
  List<Peer> get peers => _peers;

  /// Shared hikes recognised but not yet decided.
  List<PendingHike> get pending => _pending;

  /// Human-readable progress of a running transfer, e.g. "Fotos von Anna: 3/12".
  String? get progress => _progress;
  String? get lastError => _lastError;

  /// Pairing requests from others (to show the accept dialog).
  Stream<Contact> get incomingRequests => _incoming.stream;

  Peer? peerOf(String userId) => _peers.where((p) => p.userId == userId).firstOrNull;

  // ---- SyncService ----

  @override
  bool get enabled => _running;

  @override
  DateTime? get lastSync => _lastSync;

  @override
  Future<SyncResult> sync() async {
    var pulled = 0;
    for (final c in await contacts.all()) {
      final peer = peerOf(c.id);
      if (c.accepted && peer != null) pulled += await syncWith(c, peer, force: true);
    }
    return SyncResult(pulled: pulled, at: _lastSync);
  }

  // ---- lifecycle ----

  /// Starts server + discovery (when the app becomes visible).
  Future<void> start() async {
    if (_running) return;
    _running = true;
    try {
      final id = await identities.load();
      final port = await _server.start();
      _peerSub = discovery.peers.listen(_onPeers);
      await discovery.start(
        userId: id.userId,
        name: id.name,
        fingerprint: await LanCrypto.fingerprint(id.signPublic),
        port: port,
      );
    } catch (e) {
      _lastError = 'Netzwerk nicht verfügbar: $e';
      _running = false;
      await _server.stop();
    }
    notifyListeners();
  }

  /// Stops everything (when the app goes to the background).
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    await _peerSub?.cancel();
    _peerSub = null;
    await discovery.stop();
    await _server.stop();
    _peers = const [];
    notifyListeners();
  }

  /// Re-announces with a new name.
  Future<void> setName(String name) async {
    await identities.setName(name);
    if (_running) {
      await stop();
      await start();
    }
    notifyListeners();
  }

  void _onPeers(List<Peer> list) {
    _peers = list;
    notifyListeners();
    for (final peer in list) {
      unawaited(_autoSync(peer));
    }
  }

  Future<void> _autoSync(Peer peer) async {
    final c = await contacts.byId(peer.userId);
    if (c == null) return;
    // the partner may have changed their name since pairing: take it over when the key fingerprint matches
    final sameKey = peer.fingerprint.isNotEmpty && peer.fingerprint == await LanCrypto.fingerprint(c.signKey);
    final rename = sameKey && peer.name.trim().isNotEmpty && peer.name != c.name;
    await contacts.save(c.copyWith(lastSeenAt: DateTime.now(), name: rename ? peer.name.trim() : null));
    if (rename) notifyListeners();
    if (c.accepted) await syncWith(c, peer);
  }

  // ---- pairing ----

  Future<SecretKey> _keyFor(Contact c) async {
    final hit = _keys[c.id];
    if (hit != null) return hit;
    final store = identities.store;
    final saved = await store.read('roamly.key.${c.id}');
    if (saved != null) return _keys[c.id] = LanCrypto.importKey(saved);
    final id = await identities.load();
    final k = await LanCrypto.sharedKey(
      myBox: id.boxKeys,
      theirBoxPublic: c.boxKey,
      myUserId: id.userId,
      theirUserId: c.id,
    );
    await store.write('roamly.key.${c.id}', await LanCrypto.exportKey(k));
    return _keys[c.id] = k;
  }

  /// The 6-digit code both phones show for this pair.
  Future<String> pairingCode(Contact c) async {
    final id = await identities.load();
    return LanCrypto.pairingCode(id.signPublic, id.boxPublic, c.signKey, c.boxKey);
  }

  Future<LanClient> _client(Peer peer, {Contact? contact}) async => LanClient(
    identity: await identities.load(),
    host: peer.host,
    port: peer.port,
    key: contact == null ? null : await _keyFor(contact),
  );

  /// Asks [peer] to become partners. Returns the stored contact (outgoing, or accepted if they had asked too).
  Future<Contact> requestPairing(Peer peer, {ContactRelation relation = ContactRelation.partner}) async {
    final id = await identities.load();
    final client = await _client(peer);
    try {
      final answer = await client.pairRequest(PairInfo.of(id, relation: relation));
      if (answer.userId != peer.userId) throw const LanException(0, 'falsches Gerät');
      final now = DateTime.now();
      final existing = await contacts.byId(answer.userId);
      final c = Contact(
        id: answer.userId,
        name: answer.name.isEmpty ? peer.name : answer.name,
        signKey: answer.signKey,
        boxKey: answer.boxKey,
        relation: relation,
        status: answer.status == ContactStatus.accepted.name ? ContactStatus.accepted : ContactStatus.outgoing,
        lastSeenAt: now,
        lastSyncAt: existing?.lastSyncAt,
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
      );
      _keys.remove(c.id);
      await identities.store.delete('roamly.key.${c.id}');
      await contacts.save(c);
      notifyListeners();
      if (c.accepted) unawaited(syncWith(c, peer, force: true));
      return c;
    } finally {
      client.close();
    }
  }

  /// I accept an incoming request (or confirm again). Tells the other phone if it is reachable.
  Future<Contact> accept(Contact c) async {
    final updated = c.copyWith(status: ContactStatus.accepted);
    await contacts.save(updated);
    notifyListeners();
    final peer = peerOf(c.id);
    if (peer != null) unawaited(syncWith(updated, peer, force: true));
    return updated;
  }

  Future<void> decline(Contact c) async {
    await contacts.save(c.copyWith(status: ContactStatus.removed));
    notifyListeners();
  }

  /// Ends the partnership; shared hikes stay. Tells the other phone if reachable.
  Future<void> remove(Contact c) async {
    await contacts.save(c.copyWith(status: ContactStatus.removed));
    _pending = _pending.where((h) => h.contact.id != c.id).toList();
    notifyListeners();
    final peer = peerOf(c.id);
    if (peer == null) return;
    final client = await _client(peer, contact: c);
    try {
      await client.pairRemove();
    } catch (_) {
    } finally {
      client.close();
    }
  }

  // ---- LanHost (requests from the partner's phone) ----

  @override
  Future<Identity> identity() => identities.load();

  @override
  Future<Contact?> contact(String userId) => contacts.byId(userId);

  @override
  Future<SecretKey?> keyFor(String userId) async {
    final c = await contacts.byId(userId);
    return c == null ? null : _keyFor(c);
  }

  @override
  Future<ContactStatus> onPairRequest(PairInfo from) async {
    final now = DateTime.now();
    final existing = await contacts.byId(from.userId);
    final status = switch (existing?.status) {
      ContactStatus.outgoing || ContactStatus.accepted => ContactStatus.accepted, // both asked / already partners
      _ => ContactStatus.incoming,
    };
    if (existing == null || existing.signKey != from.signKey) {
      _keys.remove(from.userId);
      await identities.store.delete('roamly.key.${from.userId}');
    }
    final c = Contact(
      id: from.userId,
      name: from.name.isEmpty ? 'Roamly' : from.name,
      signKey: from.signKey,
      boxKey: from.boxKey,
      relation: from.relation,
      status: status,
      lastSeenAt: now,
      lastSyncAt: existing?.lastSyncAt,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );
    await contacts.save(c);
    if (status == ContactStatus.incoming) _incoming.add(c);
    notifyListeners();
    return status;
  }

  @override
  Future<ContactStatus?> onPairConfirm(String userId) async {
    final c = await contacts.byId(userId);
    if (c == null) return null;
    if (c.status == ContactStatus.outgoing) {
      // they accepted my request
      final updated = c.copyWith(status: ContactStatus.accepted, lastSeenAt: DateTime.now());
      await contacts.save(updated);
      notifyListeners();
      return updated.status;
    }
    return c.status;
  }

  @override
  Future<void> onUnpair(String userId) async {
    final c = await contacts.byId(userId);
    if (c == null) return;
    await contacts.save(c.copyWith(status: ContactStatus.removed));
    _pending = _pending.where((h) => h.contact.id != userId).toList();
    notifyListeners();
  }

  @override
  void onContactSeen(String userId, InternetAddress address) {
    // The partner is syncing with us: sync back if we can see them (their server port comes from discovery).
    final peer = peerOf(userId);
    if (peer == null) return;
    unawaited(() async {
      final c = await contacts.byId(userId);
      if (c != null && c.accepted) await syncWith(c, peer);
    }());
  }

  @override
  Future<Summaries> summaries(String userId, DateTime since) async {
    final ts = <TrackSummary>[];
    for (final t in await tracks.all(includeDeleted: true)) {
      if (!t.isMine || t.isActive) continue;
      if (!t.updatedAt.isAfter(since) && !t.startedAt.isAfter(since)) continue;
      ts.add(TrackSummary.of(t, t.deletedAt == null ? await tracks.points(t.id) : const []));
    }
    final ps = [
      for (final ph in await photos.all(includeDeleted: true))
        if (ph.isMine && (ph.updatedAt.isAfter(since) || ph.takenAt.isAfter(since))) PhotoMeta.of(ph),
    ];
    return Summaries(tracks: ts, photos: ps);
  }

  @override
  Future<Map<String, dynamic>?> trackWithPoints(String id) async {
    final t = await tracks.byId(id);
    if (t == null || !t.isMine || t.deletedAt != null) return null;
    return {
      'track': t.toJson(),
      'points': [for (final pt in await tracks.points(id)) pt.toJson()],
    };
  }

  @override
  Future<File?> photoFile(String id, {required bool thumb}) async {
    final ph = await photos.byId(id);
    if (ph == null || !ph.isMine || ph.deletedAt != null) return null;
    final rel = thumb ? ph.thumbPath : ph.path;
    return File(p.isAbsolute(rel) ? rel : p.join(docsDir, rel));
  }

  // ---- sync ----

  /// Syncs with a paired partner: confirms the pairing, updates hikes already shared, finds new shared hikes (they
  /// become [pending] unless decided before) and imports accepted ones. Returns the number of records pulled.
  /// One sync per partner at a time; a forced one (e.g. after "Übernehmen") waits for a running one and runs again.
  Future<int> syncWith(Contact contact, Peer peer, {bool force = false}) async {
    if (!contact.accepted) return 0;
    final running = _inFlight[contact.id];
    if (running != null) {
      if (!force) return 0;
      await running.catchError((_) => 0);
      contact = await contacts.byId(contact.id) ?? contact;
      if (!contact.accepted) return 0;
    }
    final last = _lastAttempt[contact.id];
    if (!force && last != null && DateTime.now().difference(last) < minSyncInterval) return 0;
    _lastAttempt[contact.id] = DateTime.now();
    final f = _run(contact, peer);
    _inFlight[contact.id] = f;
    try {
      return await f;
    } finally {
      if (identical(_inFlight[contact.id], f)) _inFlight.remove(contact.id);
    }
  }

  Future<int> _run(Contact contact, Peer peer) async {
    final client = await _client(peer, contact: contact);
    final started = DateTime.now();
    var pulled = 0;
    try {
      final theirStatus = await client.pairConfirm();
      if (theirStatus != ContactStatus.accepted.name) return 0; // they have not accepted (yet) or removed us

      final since = contact.lastSyncAt == null
          ? started.subtract(firstSyncWindow)
          : contact.lastSyncAt!.subtract(const Duration(days: 1));
      final remote = await client.summaries(since);
      pulled += await _applyRemoteChanges(contact, remote, client);

      final mine = <TrackSummary>[];
      for (final t in await tracks.all()) {
        if (t.isMine && !t.isActive) mine.add(TrackSummary.of(t, await tracks.points(t.id)));
      }
      final matches = matcher.find(mine: mine, theirs: remote.tracks, theirPhotos: remote.photos);
      final undecided = <PendingHike>[];
      for (final m in matches) {
        final decision = await contacts.decision(m.key(contact.id));
        if (decision == 'accepted') {
          pulled += await _import(contact, m, client);
        } else if (decision == null) {
          undecided.add(PendingHike(contact: contact, match: m));
        }
      }
      _pending = [..._pending.where((h) => h.contact.id != contact.id), ...undecided];
      // Only move the window forward when nothing is waiting for a decision (else the hint would get lost).
      final fresh = await contacts.byId(contact.id) ?? contact;
      await contacts.save(
        fresh.copyWith(lastSeenAt: DateTime.now(), lastSyncAt: undecided.isEmpty ? started : fresh.lastSyncAt),
      );
      _lastSync = DateTime.now();
      if (pulled > 0) unawaited(onPhotosImported?.call().catchError((Object _) {}));
      _lastError = null;
    } catch (e) {
      _lastError = 'Abgleich mit ${contact.name} fehlgeschlagen: ${e is LanException ? e.message : e}';
    } finally {
      client.close();
      _progress = null;
      notifyListeners();
    }
    return pulled;
  }

  /// The user said yes or no to a recognised shared hike.
  Future<void> decide(PendingHike hike, {required bool accept}) async {
    await contacts.decide(hike.key, hike.contact.id, accept);
    _pending = _pending.where((h) => h.key != hike.key).toList();
    notifyListeners();
    if (!accept) return;
    final peer = peerOf(hike.contact.id);
    if (peer == null) {
      _lastError =
          '${hike.contact.name} ist gerade nicht im WLAN – die Wanderung wird beim nächsten Treffen übertragen.';
      notifyListeners();
      return;
    }
    await syncWith(hike.contact, peer, force: true);
  }

  /// Updates and deletions of records already copied from this partner.
  Future<int> _applyRemoteChanges(Contact contact, Summaries remote, LanClient client) async {
    var n = 0;
    for (final s in remote.tracks) {
      final local = await tracks.byId(s.id);
      if (local == null || local.ownerId != contact.id) continue;
      if (s.deleted && local.deletedAt == null) {
        await tracks.saveRemote(local.copyWith(deletedAt: s.deletedAt, updatedAt: s.updatedAt), null);
        n++;
      } else if (!s.deleted && s.updatedAt.isAfter(local.updatedAt)) {
        await _fetchTrack(contact, s.id, local.hikeId, client);
        n++;
      }
    }
    for (final m in remote.photos) {
      final local = await photos.byId(m.id);
      if (local == null || local.ownerId != contact.id) continue;
      if (m.deleted && local.deletedAt == null) {
        await photos.saveRemote(local.copyWith(deletedAt: m.deletedAt, updatedAt: m.updatedAt));
        for (final rel in [local.path, local.thumbPath]) {
          final f = File(p.join(docsDir, rel));
          if (await f.exists()) await f.delete();
        }
        n++;
      } else if (!m.deleted && m.updatedAt.isAfter(local.updatedAt)) {
        await photos.saveRemote(local.copyWith(caption: m.caption, lat: m.lat, lon: m.lon, updatedAt: m.updatedAt));
        n++;
      }
    }
    return n;
  }

  Future<void> _fetchTrack(Contact contact, String id, String? hikeId, LanClient client) async {
    final data = await client.track(id);
    final j = Map<String, dynamic>.from(data['track'] as Map);
    j['ownerId'] = contact.id;
    j['hikeId'] = hikeId;
    final t = Track.fromJson(j);
    final pts = [for (final e in data['points'] as List) TrackPoint.fromJson(e as Map<String, dynamic>)];
    await tracks.saveRemote(t, pts);
  }

  /// Copies the partner's track and photos of an accepted shared hike (skipping what is already here).
  Future<int> _import(Contact contact, HikeMatch m, LanClient client) async {
    var n = 0;
    final hikeId = m.hikeId;
    final theirs = m.theirs;
    if (theirs != null) {
      final local = await tracks.byId(theirs.id);
      if (local == null || (local.deletedAt == null && theirs.updatedAt.isAfter(local.updatedAt))) {
        _progress = 'Wanderung von ${contact.name} …';
        notifyListeners();
        await _fetchTrack(contact, theirs.id, hikeId, client);
        n++;
      } else if (local.hikeId != hikeId) {
        await tracks.setHike(local.id, hikeId);
      }
    }
    final mine = await tracks.byId(m.mine.id);
    if (mine != null && mine.hikeId != hikeId) await tracks.setHike(mine.id, hikeId);

    final todo = <PhotoMeta>[];
    for (final ph in m.photos) {
      if (await photos.byId(ph.id) == null) todo.add(ph);
    }
    for (var i = 0; i < todo.length; i++) {
      final meta = todo[i];
      _progress = 'Fotos von ${contact.name}: ${i + 1}/${todo.length}';
      notifyListeners();
      final rel = p.join('photos', '${meta.id}.jpg'), relThumb = p.join('photos', '${meta.id}_t.jpg');
      await client.downloadPhoto(meta.id, File(p.join(docsDir, rel)), thumb: false);
      await client.downloadPhoto(meta.id, File(p.join(docsDir, relThumb)), thumb: true);
      await photos.saveRemote(
        Photo(
          id: meta.id,
          path: rel,
          thumbPath: relThumb,
          takenAt: meta.takenAt,
          lat: meta.lat,
          lon: meta.lon,
          // attached to their track if we have it, otherwise to my track of the hike
          trackId: theirs != null && meta.trackId == theirs.id ? theirs.id : m.mine.id,
          caption: meta.caption,
          ownerId: contact.id,
          createdAt: meta.takenAt,
          updatedAt: meta.updatedAt,
        ),
      );
      n++;
    }
    return n;
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    _incoming.close();
    super.dispose();
  }
}
