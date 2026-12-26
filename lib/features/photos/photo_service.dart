import 'dart:io';
import 'dart:isolate';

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

  Future<XFile?> takePhoto() => _picker.pickImage(source: ImageSource.camera, imageQuality: 88, maxWidth: 3000);

  Future<List<XFile>> pickFromGallery() => _picker.pickMultiImage(imageQuality: 90, maxWidth: 3000);

  /// Stores [file]. Position: [position] (camera, current GPS) → EXIF GPS → closest track point by time.
  Future<Photo> add(
    XFile file, {
    LatLng? position,
    String? trackId,
    String? placeId,
    List<TrackPoint> trackPoints = const [],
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
      final closest = trackPoints.reduce((a, b) =>
          (a.time.difference(takenAt).abs() <= b.time.difference(takenAt).abs()) ? a : b);
      if (closest.time.difference(takenAt).abs() < const Duration(minutes: 20)) pos = closest.latLng;
    }

    await File(file.path).copy(abs);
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
