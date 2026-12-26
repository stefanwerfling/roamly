import '../models/photo.dart';
import '../models/saved_place.dart';
import '../models/track.dart';

/// Repository contracts. The app talks only to these; today they are backed by SQLite (drift), later a sync layer can
/// sit behind them without touching the UI.
abstract interface class TrackRepository {
  Stream<List<Track>> watchAll();
  Future<Track?> byId(String id);

  /// The track currently being recorded or paused, if any (to resume after an app restart).
  Future<Track?> active();
  Future<void> save(Track track);
  Future<void> delete(String id);
  Future<void> addPoint(String trackId, int seq, TrackPoint point);
  Future<List<TrackPoint>> points(String trackId);
  Stream<List<TrackPoint>> watchPoints(String trackId);

  /// Tracks changed after [since] (including soft-deleted ones), for the sync service.
  Future<List<Track>> changesSince(DateTime since);
}

abstract interface class PhotoRepository {
  Stream<List<Photo>> watchAll();
  Stream<List<Photo>> watchForTrack(String trackId);
  Future<void> save(Photo photo);
  Future<void> delete(String id);
  Future<List<Photo>> changesSince(DateTime since);
}

abstract interface class SavedPlaceRepository {
  Stream<List<SavedPlace>> watchAll();
  Future<void> toggle(String regionId, String placeId);
  Future<List<SavedPlace>> changesSince(DateTime since);
}
