import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:async';

import '../../app/providers.dart';
import '../partner/partner_screen.dart';
import '../places/map_screen.dart';
import '../places/saved_screen.dart';
import '../tours/tours_screen.dart';
import '../tracking/tracks_screen.dart';

class HomeTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void go(int i) => state = i;
}

final homeTabProvider = NotifierProvider<HomeTabNotifier, int>(HomeTabNotifier.new);

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  late final AppLifecycleListener _life;
  StreamSubscription<Object>? _requests;

  @override
  void initState() {
    super.initState();
    final sync = ref.read(partnerSyncProvider);
    // partner sync (server + discovery) only while the app is visible
    unawaited(sync.start());
    // one-time clean-up: camera photos from before the gallery export go to DCIM/Roamly (copied, never deleted)
    unawaited(
      ref
          .read(photoServiceProvider)
          .exportOldToGallery()
          .then((n) {
            if (n > 0 && mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('$n ältere Fotos in die Galerie kopiert (Album „Roamly“).')));
            }
          })
          .catchError((Object _) {}),
    );
    _life = AppLifecycleListener(onShow: () => unawaited(sync.start()), onHide: () => unawaited(sync.stop()));
    _requests = sync.incomingRequests.listen((c) async {
      if (!mounted) return;
      final ok = await showPairRequestDialog(context, sync, c);
      if (ok == true) await sync.accept(c);
      if (ok == false) await sync.decline(c);
    });
  }

  @override
  void dispose() {
    _life.dispose();
    _requests?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(homeTabProvider);
    final saved = ref.watch(savedIdsProvider).length;
    final recording = ref.watch(trackingProvider.select((s) => s.active));
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: ListenableBuilder(
        listenable: ref.watch(partnerSyncProvider),
        builder: (context, child) {
          final sync = ref.read(partnerSyncProvider);
          final banner = sync.pending.isNotEmpty || sync.progress != null;
          return Column(
            children: [
              const PartnerBanner(),
              // the banner already covers the status bar
              Expanded(
                child: MediaQuery.removePadding(context: context, removeTop: banner, child: child!),
              ),
            ],
          );
        },
        child: IndexedStack(index: tab, children: const [MapScreen(), ToursScreen(), SavedScreen(), TracksScreen()]),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: ref.read(homeTabProvider.notifier).go,
        destinations: [
          const NavigationDestination(icon: Icon(Icons.map_outlined), selectedIcon: Icon(Icons.map), label: 'Karte'),
          const NavigationDestination(
            icon: Icon(Icons.signpost_outlined),
            selectedIcon: Icon(Icons.signpost),
            label: 'Touren',
          ),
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
