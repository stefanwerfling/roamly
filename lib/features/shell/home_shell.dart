import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../places/map_screen.dart';
import '../places/saved_screen.dart';
import '../tracking/tracks_screen.dart';

class HomeTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void go(int i) => state = i;
}

final homeTabProvider = NotifierProvider<HomeTabNotifier, int>(HomeTabNotifier.new);

class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(homeTabProvider);
    final saved = ref.watch(savedIdsProvider).length;
    final recording = ref.watch(trackingProvider.select((s) => s.active));
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: IndexedStack(index: tab, children: const [MapScreen(), SavedScreen(), TracksScreen()]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: ref.read(homeTabProvider.notifier).go,
        destinations: [
          const NavigationDestination(icon: Icon(Icons.map_outlined), selectedIcon: Icon(Icons.map), label: 'Karte'),
          NavigationDestination(
            icon: Badge(isLabelVisible: saved > 0, label: Text('$saved'), child: const Icon(Icons.bookmark_border)),
            selectedIcon: Badge(isLabelVisible: saved > 0, label: Text('$saved'), child: const Icon(Icons.bookmark)),
            label: 'Merkliste',
          ),
          NavigationDestination(
            icon: Badge(isLabelVisible: recording, smallSize: 9, child: const Icon(Icons.hiking_outlined)),
            selectedIcon: Badge(isLabelVisible: recording, smallSize: 9, child: const Icon(Icons.hiking)),
            label: 'Wanderungen',
          ),
        ],
      ),
    );
  }
}
