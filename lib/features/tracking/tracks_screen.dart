import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/geo/geo_math.dart';

String formatDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}, '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class TracksScreen extends ConsumerWidget {
  const TracksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(tracksProvider);
    final photos = ref.watch(photosProvider).value ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('Meine Wanderungen')),
      body: tracks.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (list) {
          if (list.isEmpty) {
            return const _Empty(
              icon: Icons.hiking,
              text: 'Noch keine Wanderungen.\nStarte auf der Karte eine Aufzeichnung — Strecke, Zeit, Höhenmeter und '
                  'Fotos werden gespeichert.',
            );
          }
          final total = list.fold<double>(0, (a, t) => a + t.distanceM);
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text('${list.length} Wanderungen · ${GeoMath.formatDistance(total)} insgesamt',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
              for (final t in list)
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: t.isActive ? const Color(0xffc8553d) : const Color(0xff7656b8),
                    foregroundColor: Colors.white,
                    child: Icon(t.isActive ? Icons.fiber_manual_record : Icons.hiking),
                  ),
                  title: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text([
                    formatDate(t.startedAt),
                    GeoMath.formatDistance(t.distanceM),
                    GeoMath.formatDuration(Duration(seconds: t.movingS)),
                    '↑ ${t.ascentM.round()} m',
                  ].join(' · ')),
                  trailing: _photoCount(photos.where((p) => p.trackId == t.id).length),
                  onTap: () => context.push('/track/${t.id}'),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget? _photoCount(int n) => n == 0
      ? null
      : Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.photo_outlined, size: 18), Text(' $n')]);
}

class _Empty extends StatelessWidget {
  const _Empty({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 56, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
          ]),
        ),
      );
}

class EmptyHint extends _Empty {
  const EmptyHint({super.key, required super.icon, required super.text});
}

