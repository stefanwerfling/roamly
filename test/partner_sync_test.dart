import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:roamly/data/db/database.dart';
import 'package:roamly/data/models/contact.dart';
import 'package:roamly/data/models/photo.dart';
import 'package:roamly/data/models/track.dart';
import 'package:roamly/data/repositories/drift_repositories.dart';
import 'package:roamly/features/partner/partner_sync.dart';
import 'package:roamly/services/identity_service.dart';
import 'package:roamly/services/lan/peer_discovery.dart';

/// Discovery stand-in: the test decides who sees whom.
class FakeDiscovery implements PeerDiscovery {
  final _c = StreamController<List<Peer>>.broadcast();
  List<Peer> _current = const [];
  int? port;
  String? userId, name, fingerprint;

  @override
  Stream<List<Peer>> get peers => _c.stream;

  @override
  List<Peer> get current => _current;

  @override
  Future<void> start({
    required String userId,
    required String name,
    required String fingerprint,
    required int port,
  }) async {
    this.port = port;
    this.userId = userId;
    this.name = name;
    this.fingerprint = fingerprint;
  }

  @override
  Future<void> stop() async {}

  void show(List<Peer> peers) {
    _current = peers;
    _c.add(peers);
  }
}

class Phone {
  Phone(this.label, this.dir)
    : db = AppDatabase(NativeDatabase.memory()),
      discovery = FakeDiscovery(),
      identities = IdentityService(MemorySecretStore());

  final String label;
  final Directory dir;
  final AppDatabase db;
  final FakeDiscovery discovery;
  final IdentityService identities;
  late final tracks = DriftTrackRepository(db);
  late final photos = DriftPhotoRepository(db);
  late final contacts = DriftContactRepository(db);
  late final sync = PartnerSync(
    identities: identities,
    contacts: contacts,
    tracks: tracks,
    photos: photos,
    docsDir: dir.path,
    discovery: discovery,
    minSyncInterval: Duration.zero,
    onPhotosImported: () async => galleryRuns++,
  );
  int galleryRuns = 0;

  Peer get asPeer => Peer(
    userId: discovery.userId!,
    name: discovery.name ?? label,
    fingerprint: discovery.fingerprint ?? '',
    host: '127.0.0.1',
    port: discovery.port!,
  );

  /// Records a finished walk: one point every 10 s, heading east, [northM] metres off the common line.
  Future<Track> walk(String id, DateTime start, Duration length, {double northM = 0}) async {
    final t = Track(
      id: id,
      name: 'Wanderung $label',
      startedAt: start,
      endedAt: start.add(length),
      status: TrackStatus.finished,
      createdAt: start,
      updatedAt: start.add(length),
      distanceM: length.inSeconds * 1.1,
    );
    await tracks.save(t);
    var seq = 0;
    for (var s = 0; s <= length.inSeconds; s += 10) {
      await tracks.addPoint(
        id,
        seq++,
        TrackPoint(
          lat: 50.894 + northM / 111320,
          lon: 11.21 + s * 1.1 / (111320 * math.cos(50.894 * math.pi / 180)),
          time: start.add(Duration(seconds: s)),
        ),
      );
    }
    return (await tracks.byId(id))!;
  }

  Future<Photo> photo(String id, DateTime at, {String? trackId, int size = 300000}) async {
    final rel = p.join('photos', '$id.jpg'), relThumb = p.join('photos', '${id}_t.jpg');
    await Directory(p.join(dir.path, 'photos')).create(recursive: true);
    await File(p.join(dir.path, rel)).writeAsBytes(List.generate(size, (i) => (i * 7 + id.length) & 0xff));
    await File(p.join(dir.path, relThumb)).writeAsBytes(List.generate(2000, (i) => i & 0xff));
    final ph = Photo(
      id: id,
      path: rel,
      thumbPath: relThumb,
      takenAt: at,
      lat: 50.894,
      lon: 11.2105,
      trackId: trackId,
      createdAt: at,
      updatedAt: at,
    );
    await photos.save(ph);
    return ph;
  }
}

void main() {
  late Directory tmp;
  late Phone stefan, anna;
  final t0 = DateTime.now().subtract(const Duration(days: 2));

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('roamly_sync');
    stefan = Phone('Stefan', await Directory(p.join(tmp.path, 's')).create());
    anna = Phone('Anna', await Directory(p.join(tmp.path, 'a')).create());
    await stefan.identities.setName('Stefan');
    await anna.identities.setName('Anna');
    await stefan.sync.start();
    await anna.sync.start();
    expect(stefan.sync.lastError, isNull);
    expect(anna.sync.running, isTrue);
  });

  tearDown(() async {
    await stefan.sync.stop();
    await anna.sync.stop();
    await stefan.db.close();
    await anna.db.close();
    await tmp.delete(recursive: true);
  });

  Future<void> pair() async {
    final requests = <Contact>[];
    final sub = anna.sync.incomingRequests.listen(requests.add);
    final out = await stefan.sync.requestPairing(anna.asPeer);
    expect(out.status, ContactStatus.outgoing);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(requests.single.name, 'Stefan');
    expect(
      await stefan.sync.pairingCode(out),
      await anna.sync.pairingCode(requests.single),
      reason: 'same code on both',
    );
    // nothing is shared before Anna accepts
    expect((await anna.contacts.byId(stefan.discovery.userId!))!.status, ContactStatus.incoming);
    anna.discovery.show([stefan.asPeer]);
    stefan.discovery.show([anna.asPeer]);
    await anna.sync.accept(requests.single);
    await _settle(() async => (await stefan.contacts.byId(anna.discovery.userId!))!.accepted);
    await sub.cancel();
  }

  test('pairing needs both sides; then a shared hike is recognised, accepted and copied with all photos', () async {
    await stefan.walk('s-track', t0, const Duration(minutes: 40));
    await anna.walk('a-track', t0.add(const Duration(minutes: 1)), const Duration(minutes: 38), northM: 20);
    await anna.photo('a-p1', t0.add(const Duration(minutes: 5)), trackId: 'a-track', size: 2500000); // > 1 chunk
    await anna.photo('a-p2', t0.add(const Duration(minutes: 20)), trackId: 'a-track');
    await anna.photo('a-other', t0.subtract(const Duration(days: 1))); // another day: not shared

    await pair();
    await stefan.sync.syncWith((await stefan.contacts.byId(anna.discovery.userId!))!, anna.asPeer, force: true);
    expect(stefan.sync.pending, hasLength(1));
    final hike = stefan.sync.pending.single;
    expect(hike.match.theirs!.id, 'a-track');
    expect(hike.match.photos.map((p) => p.id), unorderedEquals(['a-p1', 'a-p2']));

    await stefan.sync.decide(hike, accept: true);
    expect(stefan.sync.lastError, isNull);
    final copy = (await stefan.tracks.byId('a-track'))!;
    expect(copy.ownerId, anna.discovery.userId);
    expect(copy.hikeId, (await stefan.tracks.byId('s-track'))!.hikeId);
    expect(copy.hikeId, 'a-track', reason: 'smaller id');
    expect((await stefan.tracks.points('a-track')).length, (await anna.tracks.points('a-track')).length);
    for (final id in ['a-p1', 'a-p2']) {
      final ph = (await stefan.photos.byId(id))!;
      expect(ph.ownerId, anna.discovery.userId);
      expect(
        await File(p.join(stefan.dir.path, ph.path)).readAsBytes(),
        await File(p.join(anna.dir.path, 'photos', '$id.jpg')).readAsBytes(),
        reason: 'original, byte for byte',
      );
    }
    expect(await stefan.photos.byId('a-other'), isNull);
    expect(stefan.sync.pending, isEmpty);
    expect(stefan.galleryRuns, greaterThan(0), reason: 'received photos go to the gallery too');

    // Anna's side recognises the same hike with the same id
    await anna.sync.syncWith((await anna.contacts.byId(stefan.discovery.userId!))!, stefan.asPeer, force: true);
    expect(anna.sync.pending.single.match.hikeId, 'a-track');
  });

  test('declined hikes are not offered again; later changes and deletions of shared photos arrive', () async {
    await stefan.walk('s-track', t0, const Duration(minutes: 40));
    await anna.walk('a-track', t0, const Duration(minutes: 40));
    await anna.photo('a-p1', t0.add(const Duration(minutes: 5)), trackId: 'a-track');
    await pair();
    final c = (await stefan.contacts.byId(anna.discovery.userId!))!;

    await stefan.sync.syncWith(c, anna.asPeer, force: true);
    await stefan.sync.decide(stefan.sync.pending.single, accept: true);
    expect(await stefan.photos.byId('a-p1'), isNotNull);

    // Anna adds a photo to the shared hike and deletes the first one
    await anna.photo('a-p2', t0.add(const Duration(minutes: 30)), trackId: 'a-track');
    await anna.photos.delete('a-p1');
    await stefan.sync.syncWith((await stefan.contacts.byId(c.id))!, anna.asPeer, force: true);
    expect(stefan.sync.pending, isEmpty, reason: 'already accepted: no new question');
    expect(await stefan.photos.byId('a-p2'), isNotNull);
    expect((await stefan.photos.byId('a-p1'))!.deletedAt, isNotNull);
    expect(await File(p.join(stefan.dir.path, 'photos', 'a-p1.jpg')).exists(), isFalse);

    // Anna declines on her side: not asked again
    final ac = (await anna.contacts.byId(stefan.discovery.userId!))!;
    await anna.sync.syncWith(ac, stefan.asPeer, force: true);
    await anna.sync.decide(anna.sync.pending.single, accept: false);
    await anna.sync.syncWith(ac, stefan.asPeer, force: true);
    expect(anna.sync.pending, isEmpty);
    expect(await anna.tracks.byId('s-track'), isNull);
  });

  test('a new name on the partner phone shows up on mine the next time it is seen', () async {
    await pair();
    expect((await stefan.contacts.byId(anna.discovery.userId!))!.name, 'Anna');
    await anna.sync.setName('Anna Maria');
    stefan.discovery.show([anna.asPeer]);
    await _settle(() async => (await stefan.contacts.byId(anna.discovery.userId!))!.name == 'Anna Maria');
    // a stranger announcing the same id with another key cannot rename her
    stefan.discovery.show([
      Peer(userId: anna.discovery.userId!, name: 'Fake', fingerprint: 'abc', host: '127.0.0.1', port: 1),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect((await stefan.contacts.byId(anna.discovery.userId!))!.name, 'Anna Maria');
  });

  test('without pairing nothing can be read; after removal syncing stops', () async {
    await anna.walk('a-track', t0, const Duration(minutes: 40));
    await stefan.walk('s-track', t0, const Duration(minutes: 40));
    // Stefan asks, Anna never accepts
    final out = await stefan.sync.requestPairing(anna.asPeer);
    final n = await stefan.sync.syncWith(out.copyWith(status: ContactStatus.accepted), anna.asPeer, force: true);
    expect(n, 0);
    expect(stefan.sync.pending, isEmpty);

    await anna.sync.accept((await anna.contacts.byId(stefan.discovery.userId!))!);
    await stefan.sync.onPairConfirm(anna.discovery.userId!);
    stefan.discovery.show([anna.asPeer]);
    anna.discovery.show([stefan.asPeer]);
    final c = (await stefan.contacts.byId(anna.discovery.userId!))!;
    expect(c.accepted, isTrue);
    await anna.sync.remove((await anna.contacts.byId(stefan.discovery.userId!))!);
    expect((await stefan.contacts.byId(c.id))!.status, ContactStatus.removed, reason: 'told the other phone');
    expect(await stefan.sync.syncWith(c, anna.asPeer, force: true), 0);
  });
}

Future<void> _settle(Future<bool> Function() done) async {
  for (var i = 0; i < 100; i++) {
    if (await done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('condition not reached');
}
