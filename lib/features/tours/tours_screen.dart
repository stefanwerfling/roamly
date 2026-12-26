import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/geo/geo_math.dart';
import 'tour.dart';
import 'tour_widgets.dart';
import 'tours_state.dart';

enum _Sort { number, near, short }

/// "Touren": our suggested hikes. Tap = show on the map, bookmark = Merkliste.
class ToursScreen extends ConsumerStatefulWidget {
  const ToursScreen({super.key});

  @override
  ConsumerState<ToursScreen> createState() => _ToursScreenState();
}

class _ToursScreenState extends ConsumerState<ToursScreen> {
  _Sort _sort = _Sort.number;
  TourLevel? _level;
  final _tags = <String>{};

  @override
  Widget build(BuildContext context) {
    final tours = ref.watch(toursProvider);
    final pos = ref.watch(locationProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Touren'),
        actions: [
          PopupMenuButton<_Sort>(
            tooltip: 'Sortieren',
            icon: const Icon(Icons.sort),
            initialValue: _sort,
            onSelected: (s) => setState(() => _sort = s),
            itemBuilder: (_) => [
              const PopupMenuItem(value: _Sort.number, child: Text('Nach Nummer')),
              PopupMenuItem(value: _Sort.near, enabled: pos != null, child: const Text('In meiner Nähe')),
              const PopupMenuItem(value: _Sort.short, child: Text('Kürzeste zuerst')),
            ],
          ),
        ],
      ),
      body: tours.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Touren konnten nicht geladen werden:\n$e')),
        data: (all) {
          double? distTo(Tour t) {
            final s = t.start;
            return pos == null || s == null ? null : GeoMath.distanceM(pos.latitude, pos.longitude, s.lat!, s.lon!);
          }

          final list = [
            for (final t in all)
              if ((_level == null || t.level == _level) && _tags.every(t.tags.contains)) t,
          ];
          switch (_sort) {
            case _Sort.number:
              break;
            case _Sort.near:
              list.sort((a, b) => (distTo(a) ?? 1e12).compareTo(distTo(b) ?? 1e12));
            case _Sort.short:
              list.sort(
                (a, b) => (a.distanceKm <= 0 ? 999 : a.distanceKm).compareTo(b.distanceKm <= 0 ? 999 : b.distanceKm),
              );
          }
          final total = all.fold<double>(0, (s, t) => s + t.distanceKm);
          return ListView(
            // landscape: keep clear of the system navigation bar at the side
            padding: EdgeInsets.only(
              bottom: 16,
              left: MediaQuery.paddingOf(context).left,
              right: MediaQuery.paddingOf(context).right,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text(
                  '${all.length} Rundwege im Thüringer Wald, zusammen gut ${total.round()} km. '
                  'Tippe eine Tour an, um ihre Punkte auf der Karte zu sehen.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Row(
                  children: [
                    for (final l in TourLevel.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(levelText(l)),
                          selected: _level == l,
                          onSelected: (on) => setState(() => _level = on ? l : null),
                        ),
                      ),
                    for (final (tag, label) in const [
                      ('familie', 'Familie'),
                      ('hund', 'Hund'),
                      ('imbiss', 'Einkehr'),
                      ('ausblick', 'Ausblick'),
                      ('kultur', 'Kultur'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          label: Text(label),
                          selected: _tags.contains(tag),
                          onSelected: (on) => setState(() => on ? _tags.add(tag) : _tags.remove(tag)),
                        ),
                      ),
                  ],
                ),
              ),
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: Text('Keine Tour passt zum Filter.')),
                ),
              for (final t in list) _TourTile(t, distTo(t)),
            ],
          );
        },
      ),
    );
  }
}

class _TourTile extends StatelessWidget {
  const _TourTile(this.t, this.dist);

  final Tour t;
  final double? dist;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Consumer(
      builder: (context, ref, _) => InkWell(
        onTap: () => showTourOnMap(ref, t),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TourNumber(t.number),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                    if (t.subtitle.isNotEmpty)
                      Text(t.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 4),
                    TourFacts(t),
                    if (dist != null)
                      Text(
                        'Start ${GeoMath.formatDistance(dist!)} entfernt',
                        style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              TourSaveButton(t, compact: true),
            ],
          ),
        ),
      ),
    );
  }
}
