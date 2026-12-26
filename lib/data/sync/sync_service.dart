import '../models/syncable.dart';

/// Result of a sync run.
class SyncResult {
  const SyncResult({this.pushed = 0, this.pulled = 0, this.conflicts = 0, this.at});

  final int pushed;
  final int pulled;
  final int conflicts;
  final DateTime? at;
}

/// Transport to a backend, e.g. REST: `POST /{entityType}` with [Syncable.toJson], `GET /changes?since=`.
/// Not implemented yet — see [NoopSyncService].
abstract interface class SyncApi {
  Future<String> push(Syncable record);
  Future<List<Map<String, dynamic>>> pull(String entityType, DateTime since);
}

/// Synchronises local records with a backend. Plugged into the app via the `syncServiceProvider`; repositories expose
/// `changesSince` for push, records carry `syncStatus` / `remoteRevision` / `deletedAt` for merge.
abstract interface class SyncService {
  bool get enabled;
  DateTime? get lastSync;
  Future<SyncResult> sync();
}

/// Default while Roamly is local-only: does nothing.
class NoopSyncService implements SyncService {
  const NoopSyncService();

  @override
  bool get enabled => false;

  @override
  DateTime? get lastSync => null;

  @override
  Future<SyncResult> sync() async => const SyncResult();
}
