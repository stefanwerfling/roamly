import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Absolute base folders. Stored file paths are relative to [docs], because the app container path can change
/// between installs / updates on iOS.
class AppPaths {
  AppPaths._(this.docs, this.temp);

  final String docs;
  final String temp;

  static late AppPaths instance;

  static Future<AppPaths> init() async {
    final docs = (await getApplicationDocumentsDirectory()).path;
    final temp = (await getTemporaryDirectory()).path;
    await Directory(p.join(docs, 'photos')).create(recursive: true);
    return instance = AppPaths._(docs, temp);
  }

  /// For tests.
  static AppPaths forTest(String root) => instance = AppPaths._(root, root);

  String abs(String relative) => p.isAbsolute(relative) ? relative : p.join(docs, relative);
}
