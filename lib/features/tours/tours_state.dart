import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tour.dart';

final toursProvider = FutureProvider<List<Tour>>((ref) => Tour.load());

class _SelectedTour extends Notifier<int?> {
  @override
  int? build() => null;

  void select(int? number) => state = number;
}

/// The tour shown on the map (its points + card), by number.
final selectedTourProvider = NotifierProvider<_SelectedTour, int?>(_SelectedTour.new);
