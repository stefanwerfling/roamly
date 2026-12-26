import 'dart:io';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:native_exif/native_exif.dart';
import 'package:path/path.dart' as p;

import '../../core/geo/latlng.dart';
import '../../data/models/photo.dart';
import '../../data/models/syncable.dart';
import '../../data/models/track.dart';
import '../../data/repositories/repositories.dart';
import '../../services/app_paths.dart';

/// Takes / imports photos, stores them in the app folder with a thumbnail, and finds their position.
class PhotoService {
  PhotoService(this._repo, {ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  final PhotoRepository _repo;
  final ImagePicker _picker;

  static const _gallery = MethodChannel('com.roamly/gallery');

  /// Camera photo in full quality (it is also saved to the gallery, see [add]).
  Future<XFile?> takePhoto() => _picker.pickImage(source: ImageSource.camera, requestFullMetadata: true);

  Future<List<XFile>> pickFromGallery() => _picker.pickMultiImage(imageQuality: 90, maxWidth: 3000);

  /// Stores [file]. Position: [position] (camera, current GPS) → EXIF GPS → closest track point by time.
  Future<Photo> add(
    XFile file, {
    LatLng? position,
    String? trackId,
    String? placeId,
    List<TrackPoint> trackPoints = const [],
    bool saveToGallery = false,
  }) async {
    final id = newId();
    final rel = p.join('photos', '$id.jpg');
    final relThumb = p.join('photos', '${id}_t.jpg');
    final abs = AppPaths.instance.abs(rel), absThumb = AppPaths.instance.abs(relThumb);

    DateTime takenAt = DateTime.now();
    LatLng? pos = position;
    try {
      final exif = await Exif.fromPath(file.path);
      final date = await exif.getOriginalDate();
      if (date != null) takenAt = date;
      if (pos == null) {
        final c = await exif.getLatLong();
        if (c != null && (c.latitude != 0 || c.longitude != 0)) pos = LatLng(c.latitude, c.longitude);
      }
      await exif.close();
    } catch (_) {
      // no / unreadable EXIF
    }
    if (pos == null && trackPoints.isNotEmpty) {
      final closest = trackPoints.reduce(
        (a, b) => (a.time.difference(takenAt).abs() <= b.time.difference(takenAt).abs()) ? a : b,
      );
      if (closest.time.difference(takenAt).abs() < const Duration(minutes: 20)) pos = closest.latLng;
    }

    await File(file.path).copy(abs);
    if (saveToGallery && await _toGallery(abs, id, takenAt, pos)) await _markExported({id});
    await Isolate.run(() => _thumbnail(abs, absThumb));

    final now = DateTime.now();
    final photo = Photo(
      id: id,
      path: rel,
      thumbPath: relThumb,
      takenAt: takenAt,
      lat: pos?.lat,
      lon: pos?.lon,
      trackId: trackId,
      placeId: placeId,
      createdAt: now,
      updatedAt: now,
    );
    await _repo.save(photo);
    return photo;
  }

  /// Puts a camera photo into DCIM/Roamly (own album in the gallery), with position and time in its EXIF.
  /// Failing here never loses the photo – it is already in the app.
  Future<bool> _toGallery(String abs, String id, DateTime takenAt, LatLng? pos) async {
    // work on a temporary copy: the app's own file is never modified
    final tmp = File(p.join(AppPaths.instance.temp, 'gallery_$id.jpg'));
    try {
      await File(abs).copy(tmp.path);
    } catch (e) {
      debugPrint('Not saved to gallery: $e');
      return false;
    }
    try {
      final exif = await Exif.fromPath(tmp.path);
      final values = <String, Object>{};
      if (await exif.getOriginalDate() == null) {
        final d = takenAt;
        String two(int v) => v.toString().padLeft(2, '0');
        values['DateTimeOriginal'] =
            '${d.year}:${two(d.month)}:${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
      }
      if (pos != null && await exif.getLatLong() == null) {
        values['GPSLatitude'] = pos.lat;
        values['GPSLongitude'] = pos.lon;
      }
      if (values.isNotEmpty) await exif.writeAttributes(values);
      await exif.close();
    } catch (e) {
      debugPrint('EXIF not written: $e');
    }
    try {
      final d = takenAt;
      String two(int v) => v.toString().padLeft(2, '0');
      final name =
          'Roamly_${d.year}${two(d.month)}${two(d.day)}_${two(d.hour)}${two(d.minute)}${two(d.second)}_'
          '${id.substring(0, 4)}.jpg';
      await _gallery.invokeMethod<String>('saveImage', {
        'path': tmp.path,
        'name': name,
        'takenAt': takenAt.millisecondsSinceEpoch,
      });
      return true;
    } catch (e) {
      debugPrint('Not saved to gallery: $e');
      return false;
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  // ---- one-time clean-up: older camera photos into the gallery ----

  File get _exportedFile => File(AppPaths.instance.abs('gallery_export.json'));

  Future<Set<String>> _exported() async {
    try {
      final f = _exportedFile;
      if (!await f.exists()) return {};
      return {for (final e in jsonDecode(await f.readAsString()) as List) e as String};
    } catch (_) {
      return {};
    }
  }

  Future<void> _lock = Future.value();

  Future<void> _markExported(Set<String> ids) => _lock = _lock.then((_) => _writeExported(ids)).catchError((_) {});

  Future<void> _writeExported(Set<String> ids) async {
    final all = {...await _exported(), ...ids};
    final tmp = File('${_exportedFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(all.toList()));
    await tmp.rename(_exportedFile.path);
  }

  /// A photo taken with the in-app camera reaches the app within moments of its capture time; a gallery import
  /// usually much later (and it is in the gallery already anyway).
  static bool takenInApp(Photo p) => p.createdAt.difference(p.takenAt).abs() < const Duration(minutes: 3);

  /// Copies own camera photos taken before photos went to the gallery, and the partner's photos, into DCIM/Roamly. Copies only: the app keeps
  /// its file, nothing is deleted. A photo counts as done only after the gallery accepted it, so a failure is
  /// retried on the next start. Returns how many were copied.
  Future<int> exportOldToGallery() {
    // one run at a time (start-up and after a partner sync): no photo is copied twice
    final run = _exportChain.then((_) => _exportOld());
    _exportChain = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  Future<void> _exportChain = Future.value();

  Future<int> _exportOld() async {
    if (!Platform.isAndroid) return 0;
    final done = await _exported();
    final checked = <String>{};
    var copied = 0;
    for (final ph in await _repo.all()) {
      if (ph.deletedAt != null || done.contains(ph.id)) continue;
      // own gallery imports are in the gallery already; the partner's photos never are on this phone
      if (ph.isMine && !takenInApp(ph)) {
        checked.add(ph.id); // gallery import: nothing to do
        continue;
      }
      final abs = AppPaths.instance.abs(ph.path);
      if (!await File(abs).exists()) continue;
      final pos = ph.lat != null && ph.lon != null ? LatLng(ph.lat!, ph.lon!) : null;
      if (await _toGallery(abs, ph.id, ph.takenAt, pos)) {
        checked.add(ph.id);
        copied++;
        if (copied % 10 == 0) await _markExported(checked); // progress survives an interruption
      }
    }
    if (checked.isNotEmpty) await _markExported(checked);
    return copied;
  }

  static void _thumbnail(String src, String dst) {
    final image = img.decodeImage(File(src).readAsBytesSync());
    if (image == null) {
      File(src).copySync(dst);
      return;
    }
    final oriented = img.bakeOrientation(image);
    final t = oriented.width >= oriented.height
        ? img.copyResize(oriented, height: 256)
        : img.copyResize(oriented, width: 256);
    File(dst).writeAsBytesSync(img.encodeJpg(t, quality: 82));
  }

  /// Soft-deletes the record and removes the files.
  Future<void> delete(Photo photo) async {
    await _repo.delete(photo.id);
    for (final f in [photo.path, photo.thumbPath]) {
      final file = File(AppPaths.instance.abs(f));
      if (await file.exists()) await file.delete();
    }
  }
}
