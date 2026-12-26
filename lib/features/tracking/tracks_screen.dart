import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/geo/geo_math.dart';
import '../../data/models/contact.dart';
import '../../data/models/track.dart';
import '../partner/partner_screen.dart';

String formatDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}, '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class TracksScreen extends ConsumerWidget {
  const TracksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(tracksProvider);
    final photos = ref.watch(photosProvider).value ?? const [];
    final contacts = {for (final c in ref.watch(contactsProvider).value ?? const <Contact>[]) c.id: c};
    final all = tracks.value ?? const <Track>[];
    // partner of each shared hike (their copy is listed under my track, not on its own)
    final partnerOf = <String, String>{
      for (final t in all)
        if (!t.isMine && t.hikeId != null) t.hikeId!: contacts[t.ownerId]?.name ?? 'Partner',
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('Meine Wanderungen'),
        actions: [
          IconButton(
            tooltip: 'Partner',
            icon: const Icon(Icons.people_alt_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PartnerScreen())),
          ),
        ],
      ),
      body: tracks.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (everything) {
          final list = everything.where((t) => t.isMine).toList();
          if (list.isEmpty) {
            return const _Empty(
              icon: Icons.hiking,
              text:
                  'Noch keine Wanderungen.\nStarte auf der Karte eine Aufzeichnung — Strecke, Zeit, Höhenmeter und '
                  'Fotos werden gespeichert.',
            );
          }
          final total = list.fold<double>(0, (a, t) => a + t.distanceM);
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  '${list.length} Wanderungen · ${GeoMath.formatDistance(total)} insgesamt',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              for (final t in list)
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: t.isActive ? const Color(0xffc8553d) : const Color(0xff7656b8),
                    foregroundColor: Colors.white,
                    child: Icon(t.isActive ? Icons.fiber_manual_record : Icons.hiking),
                  ),
                  title: Row(
                    children: [
                      Flexible(child: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      if (partnerOf[t.hikeId] != null) ...[
                        const SizedBox(width: 6),
                        const Icon(Icons.people_alt, size: 16, color: Color(0xff1f8a86)),
                        Text(' ${partnerOf[t.hikeId]}', style: const TextStyle(fontSize: 13, color: Color(0xff1f8a86))),
                      ],
                    ],
                  ),
                  subtitle: Text(
                    [
                      formatDate(t.startedAt),
                      GeoMath.formatDistance(t.distanceM),
                      GeoMath.formatDuration(Duration(seconds: t.movingS)),
                      '↑ ${t.ascentM.round()} m',
                    ].join(' · '),
                  ),
                  trailing: _photoCount(
                    photos
                        .where(
                          (p) =>
                              p.trackId == t.id ||
                              (t.hikeId != null && all.any((o) => o.id == p.trackId && o.hikeId == t.hikeId)),
                        )
                        .length,
                  ),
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 56, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}

class EmptyHint extends _Empty {
  const EmptyHint({super.key, required super.icon, required super.text});
}
