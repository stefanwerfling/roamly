import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/geo/latlng.dart';
import '../route/route_launcher.dart';
import '../shell/home_shell.dart';
import '../tracking/tracking_panel.dart' show startHike;
import 'tour.dart';
import 'tour_overlay.dart' show tourPhotoBlue, tourRed;
import 'tours_state.dart';

const _tagIcons = <String, (IconData, String)>{
  'imbiss': (Icons.restaurant_outlined, 'Einkehr'),
  'ausblick': (Icons.wb_sunny_outlined, 'Ausblick'),
  'kultur': (Icons.account_balance_outlined, 'Kultur'),
  'natur': (Icons.eco_outlined, 'Natur'),
  'hund': (Icons.pets_outlined, 'Hundefreundlich'),
  'familie': (Icons.family_restroom_outlined, 'Familie'),
};

String levelText(TourLevel? l) => switch (l) {
  TourLevel.leicht => 'leicht',
  TourLevel.mittel => 'mittel',
  TourLevel.anspruchsvoll => 'anspruchsvoll',
  null => '',
};

/// Shows the tour on the map: switches to the map tab, selects it (the map then zooms onto its points).
void showTourOnMap(WidgetRef ref, Tour t) {
  ref.read(selectedPlaceIdProvider.notifier).select(null);
  // reset first, so tapping the same tour again zooms back onto it
  ref.read(selectedTourProvider.notifier).select(null);
  ref.read(selectedTourProvider.notifier).select(t.number);
  ref.read(homeTabProvider.notifier).go(0);
}

class TourNumber extends StatelessWidget {
  const TourNumber(this.number, {super.key, this.size = 40});

  final int number;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: const BoxDecoration(color: tourRed, shape: BoxShape.circle),
    child: Text(
      '$number',
      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * 0.42),
    ),
  );
}

/// Distance, time, level and the theme icons in one line.
class TourFacts extends StatelessWidget {
  const TourFacts(this.t, {super.key});

  final Tour t;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.bodySmall?.copyWith(color: muted);
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text([t.distanceText, t.durationText, levelText(t.level)].where((s) => s.isNotEmpty).join(' · '), style: style),
        for (final tag in t.tags)
          if (_tagIcons[tag] case (final icon, final label))
            Tooltip(
              message: label,
              child: Icon(icon, size: 16, color: muted),
            ),
      ],
    );
  }
}

/// Bookmark button for a tour (Merkliste).
class TourSaveButton extends ConsumerWidget {
  const TourSaveButton(this.t, {super.key, this.compact = false});

  final Tour t;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(savedIdsProvider).contains(t.savedId);
    final region = ref.watch(regionProvider).value;
    void toggle() {
      if (region != null) ref.read(savedPlaceRepositoryProvider).toggle(region.info.id, t.savedId);
    }

    if (compact) {
      return IconButton(
        tooltip: saved ? 'Von der Merkliste nehmen' : 'Merken',
        onPressed: toggle,
        icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
      );
    }
    return OutlinedButton.icon(
      onPressed: toggle,
      icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
      label: Text(saved ? 'Gemerkt' : 'Merken'),
    );
  }
}

/// Card at the bottom of the map while a tour is shown: what it is, the points and actions.
class TourCard extends ConsumerWidget {
  const TourCard({super.key, required this.tour});

  final Tour tour;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final t = tour;
    final tracking = ref.watch(trackingProvider.select((s) => s.active));
    final start = t.start;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: Material(
          elevation: 6,
          shadowColor: Colors.black38,
          color: cs.surface,
          borderRadius: BorderRadius.circular(22),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TourNumber(t.number, size: 36),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                            if (t.subtitle.isNotEmpty) Text(t.subtitle, style: theme.textTheme.bodySmall),
                            const SizedBox(height: 4),
                            TourFacts(t),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Schließen',
                        icon: const Icon(Icons.close),
                        onPressed: () => ref.read(selectedTourProvider.notifier).select(null),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (start != null)
                          FilledButton.icon(
                            onPressed: () => RouteLauncher.open(LatLng(start.lat!, start.lon!)),
                            icon: const Icon(Icons.directions_car_outlined),
                            label: const Text('Zum Start'),
                          ),
                        TourSaveButton(t),
                        if (!tracking)
                          OutlinedButton.icon(
                            onPressed: () => startHike(context, ref, name: 'Tour ${t.number}: ${t.title}'),
                            icon: const Icon(Icons.hiking),
                            label: const Text('Los wandern'),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (t.summary.isNotEmpty) Text(t.summary, style: theme.textTheme.bodyMedium),
                        if (t.route.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text('Wegverlauf', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 2),
                          Text(t.route, style: theme.textTheme.bodyMedium),
                        ],
                        const SizedBox(height: 10),
                        for (final p in t.points)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 11,
                                  backgroundColor: p.photo ? tourPhotoBlue : tourRed,
                                  child: Text(
                                    p.label,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(child: Text(p.name)),
                                if (p.photo) Icon(Icons.photo_camera_outlined, size: 16, color: cs.onSurfaceVariant),
                                if (!p.located)
                                  Tooltip(
                                    message: 'Nicht auf der Karte gefunden',
                                    child: Icon(Icons.location_off_outlined, size: 16, color: cs.onSurfaceVariant),
                                  ),
                              ],
                            ),
                          ),
                        if (t.parkingAddress.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Icon(Icons.local_parking, size: 18, color: cs.onSurfaceVariant),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  [t.parkingName, t.parkingAddress].where((s) => s.isNotEmpty).join(', '),
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 8),
                        Text(switch (t.pathSource) {
                          'komoot' => 'Die rote Linie ist der veröffentlichte Wegverlauf der Tour.',
                          'osm' => 'Die rote Linie folgt den OpenStreetMap-Wegen durch die Tourpunkte.',
                          _ => 'Die gestrichelte Linie verbindet die Punkte nur der Reihe nach – sie zeigt nicht den genauen Weg.',
                        }, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
