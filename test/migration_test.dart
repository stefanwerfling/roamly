import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/data/db/database.dart';
import 'package:roamly/data/repositories/drift_repositories.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('a v1 database (before partner sync) upgrades to v2 and keeps its hikes and photos', () async {
    // v1 schema = today's schema without the partner-sync additions
    final probe = AppDatabase(NativeDatabase.memory());
    await probe.customSelect('SELECT 1').get();
    final ddl =
        (await probe
                .customSelect(
                  "SELECT sql FROM sqlite_master WHERE type = 'table' AND sql IS NOT NULL AND name NOT LIKE 'sqlite_%'",
                )
                .get())
            .map((r) => r.read<String>('sql'))
            .where((s) => !s.contains('"contacts"') && !s.contains('"hike_decisions"'))
            .map((s) => s.replaceAll(RegExp(r',\s*"(owner_id|hike_id)" TEXT NULL'), ''))
            .map((s) => s.replaceAll(RegExp(r',\s*"steps" INTEGER NULL'), ''))
            .map(
              (s) => s.replaceAll(
                RegExp(r',\s*"favorite" INTEGER NOT NULL DEFAULT 0 CHECK \("favorite" IN \(0, 1\)\)'),
                '',
              ),
            )
            .toList();
    await probe.close();

    final dir = await Directory.systemTemp.createTemp('roamly_mig');
    final file = File('${dir.path}/roamly.sqlite');
    final raw = sqlite3.open(file.path);
    for (final s in ddl) {
      raw.execute(s);
    }
    final t = DateTime(2026, 12, 26, 15, 22).millisecondsSinceEpoch ~/ 1000;
    raw.execute(
      "INSERT INTO tracks (id, name, started_at, status, created_at, updated_at) VALUES ('t1', 'Schloss Tonndorf', $t, 'finished', $t, $t)",
    );
    raw.execute(
      "INSERT INTO photos (id, path, thumb_path, taken_at, track_id, created_at, updated_at) VALUES ('p1', 'photos/p1.jpg', 'photos/p1_t.jpg', $t, 't1', $t, $t)",
    );
    raw.execute('PRAGMA user_version = 1');
    raw.close();

    final db = AppDatabase(NativeDatabase(file));
    final track = (await DriftTrackRepository(db).byId('t1'))!;
    expect(track.name, 'Schloss Tonndorf');
    expect(track.isMine, isTrue, reason: 'existing hikes belong to this phone');
    expect(track.hikeId, isNull);
    expect((await DriftPhotoRepository(db).byId('p1'))!.isMine, isTrue);
    expect((await DriftPhotoRepository(db).byId('p1'))!.favorite, isFalse, reason: 'v3 column added');
    final tracksAfter = await DriftTrackRepository(db).all();
    expect(tracksAfter.every((t) => t.steps == null), isTrue, reason: 'v4 column added, old hikes have no count');
    await DriftPhotoRepository(db).setFavorite('p1', true);
    final fav = (await DriftPhotoRepository(db).byId('p1'))!;
    expect(fav.favorite, isTrue);
    expect(fav.updatedAt, DateTime.fromMillisecondsSinceEpoch(t * 1000), reason: 'a favourite is not a change to sync');
    expect(await DriftContactRepository(db).all(), isEmpty);
    await DriftTrackRepository(db).setHike('t1', 'h');
    expect((await DriftTrackRepository(db).byId('t1'))!.hikeId, 'h');
    await db.close();
    await dir.delete(recursive: true);
  });
}
