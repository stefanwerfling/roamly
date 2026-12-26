import 'package:flutter_test/flutter_test.dart';
import 'package:roamly/data/models/photo.dart';
import 'package:roamly/features/photos/photo_service.dart';

Photo _photo(DateTime taken, DateTime added) =>
    Photo(id: 'x', path: 'p', thumbPath: 't', takenAt: taken, createdAt: added, updatedAt: added);

void main() {
  final t = DateTime(2026, 12, 26, 14, 3, 10);
  test('camera photos (added right after capture) go to the gallery, imports do not', () {
    expect(PhotoService.takenInApp(_photo(t, t.add(const Duration(seconds: 4)))), isTrue);
    expect(PhotoService.takenInApp(_photo(t, t.add(const Duration(hours: 3)))), isFalse, reason: 'imported later');
    expect(PhotoService.takenInApp(_photo(t, t.add(const Duration(days: 2)))), isFalse);
  });
}
