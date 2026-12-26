import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/models/contact.dart';
import '../../services/identity_service.dart';
import '../../services/lan/peer_discovery.dart';
import '../tracking/tracks_screen.dart' show formatDate;
import 'partner_sync.dart';

String formatCode(String code) => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

/// Asks for this phone's display name (shown to the partner). Returns null if cancelled.
Future<String?> askOwnName(BuildContext context, String current) {
  final c = TextEditingController(text: current);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Dein Name'),
      content: TextField(
        controller: c,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(hintText: 'z. B. Stefan', helperText: 'Sieht dein Partner auf seinem Handy.'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('Speichern')),
      ],
    ),
  );
}

/// "Anna möchte sich verbinden" with the check code. Returns true (accept), false (decline) or null (later).
Future<bool?> showPairRequestDialog(BuildContext context, PartnerSync sync, Contact c) async {
  final code = await sync.pairingCode(c);
  if (!context.mounted) return null;
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.favorite_outline),
      title: Text('${c.name} möchte sich als ${c.relation.label} verbinden'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Steht auf beiden Handys derselbe Code?'),
          const SizedBox(height: 12),
          _Code(code),
          const SizedBox(height: 12),
          const Text('Danach werden gemeinsame Wanderungen (Strecke und Fotos) im WLAN abgeglichen.'),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Ablehnen')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Annehmen')),
      ],
    ),
  );
}

class _Code extends StatelessWidget {
  const _Code(this.code);

  final String code;

  @override
  Widget build(BuildContext context) => Text(
    formatCode(code),
    style: Theme.of(context).textTheme.headlineMedium
        ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 4, fontFeatures: const [FontFeature.tabularFigures()]),
  );
}

class PartnerScreen extends ConsumerStatefulWidget {
  const PartnerScreen({super.key});

  @override
  ConsumerState<PartnerScreen> createState() => _PartnerScreenState();
}

class _PartnerScreenState extends ConsumerState<PartnerScreen> {
  Identity? _me;
  String? _busy; // userId of a peer being asked

  @override
  void initState() {
    super.initState();
    _loadMe(askIfMissing: true);
  }

  Future<void> _loadMe({bool askIfMissing = false}) async {
    final me = await ref.read(identityServiceProvider).load();
    if (!mounted) return;
    setState(() => _me = me);
    if (askIfMissing && !me.hasName) await _editName();
  }

  Future<void> _editName() async {
    final name = await askOwnName(context, _me?.name ?? '');
    if (name == null || name.isEmpty) return;
    await ref.read(partnerSyncProvider).setName(name);
    await _loadMe();
  }

  Future<void> _ask(PartnerSync sync, Peer peer) async {
    if (!(_me?.hasName ?? false)) {
      await _editName();
      if (!(_me?.hasName ?? false)) return;
    }
    setState(() => _busy = peer.userId);
    try {
      final c = await sync.requestPairing(peer);
      final code = await sync.pairingCode(c);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(c.accepted ? 'Verbunden mit ${c.name}' : 'Anfrage an ${c.name} gesendet'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                c.accepted
                    ? 'Ihr seid jetzt Partner.'
                    : 'Auf dem anderen Handy erscheint jetzt die Anfrage. Prüft, dass dort derselbe Code steht, '
                          'und nehmt sie an:',
              ),
              const SizedBox(height: 12),
              _Code(code),
            ],
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${peer.name} ist nicht erreichbar.')));
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _remove(PartnerSync sync, Contact c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${c.name} entfernen?'),
        content: const Text('Es wird nichts mehr abgeglichen. Gemeinsame Wanderungen, die schon da sind, bleiben.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Entfernen')),
        ],
      ),
    );
    if (ok == true) await sync.remove(c);
  }

  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(partnerSyncProvider);
    final contacts = ref.watch(contactsProvider).value ?? const <Contact>[];
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final known = {for (final c in contacts) c.id: c};
        final shown = contacts.where((c) => c.status != ContactStatus.removed).toList();
        final nearby = [
          for (final p in sync.peers)
            if (known[p.userId] == null ||
                !{ContactStatus.accepted, ContactStatus.outgoing}.contains(known[p.userId]!.status))
              p,
        ];
        return Scaffold(
          appBar: AppBar(title: const Text('Partner')),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: Text(_me?.hasName ?? false ? _me!.name : 'Name festlegen'),
                subtitle: const Text('So heißt du auf dem Handy deines Partners'),
                trailing: const Icon(Icons.edit_outlined),
                onTap: _editName,
              ),
              if (sync.progress != null) ...[
                const LinearProgressIndicator(),
                Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), child: Text(sync.progress!)),
              ],
              if (sync.lastError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(sync.lastError!, style: TextStyle(color: theme.colorScheme.error)),
                ),
              _Header('Deine Partner'),
              if (shown.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'Noch niemand verbunden. Öffnet Roamly auf beiden Handys im selben WLAN (oder über den Hotspot '
                    'eines Handys) – das andere Handy erscheint dann unten.',
                  ),
                ),
              for (final c in shown) _contactTile(context, sync, c),
              _Header('In der Nähe'),
              if (!sync.running)
                const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('Suche ist aus (kein WLAN?).'))
              else if (nearby.isEmpty)
                const ListTile(
                  leading: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
                  title: Text('Suche nach Roamly im WLAN …'),
                )
              else
                for (final p in nearby)
                  ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.smartphone)),
                    title: Text(p.name),
                    subtitle: const Text('Tippen, um als Partner zu verbinden'),
                    trailing: _busy == p.userId
                        ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
                        : const Icon(Icons.person_add_alt_1_outlined),
                    onTap: _busy == null ? () => _ask(sync, p) : null,
                  ),
            ],
          ),
        );
      },
    );
  }

  Widget _contactTile(BuildContext context, PartnerSync sync, Contact c) {
    final online = sync.peerOf(c.id) != null;
    final subtitle = switch (c.status) {
      ContactStatus.accepted => [
        c.relation.label,
        online ? 'im WLAN' : (c.lastSeenAt == null ? null : 'zuletzt gesehen ${formatDate(c.lastSeenAt!)}'),
        if (c.lastSyncAt != null) 'abgeglichen ${formatDate(c.lastSyncAt!)}',
      ].whereType<String>().join(' · '),
      ContactStatus.outgoing => 'Wartet auf Bestätigung von ${c.name}',
      ContactStatus.incoming => 'Möchte sich mit dir verbinden',
      ContactStatus.removed => 'Entfernt',
    };
    return ListTile(
      leading: Badge(
        isLabelVisible: online,
        smallSize: 10,
        backgroundColor: const Color(0xff3f8f4f),
        child: CircleAvatar(
          backgroundColor: const Color(0xff1f8a86),
          foregroundColor: Colors.white,
          child: Text(c.initial),
        ),
      ),
      title: Text(c.name),
      subtitle: Text(subtitle),
      trailing: switch (c.status) {
        ContactStatus.incoming => FilledButton(
          onPressed: () async {
            final ok = await showPairRequestDialog(context, sync, c);
            if (ok == true) await sync.accept(c);
            if (ok == false) await sync.decline(c);
          },
          child: const Text('Prüfen'),
        ),
        ContactStatus.accepted => PopupMenuButton<String>(
          onSelected: (v) async {
            if (v == 'sync') {
              final peer = sync.peerOf(c.id);
              if (peer == null) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('${c.name} ist gerade nicht im WLAN.')));
              } else {
                await sync.syncWith(c, peer, force: true);
              }
            }
            if (v == 'remove' && context.mounted) await _remove(sync, c);
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'sync', enabled: online, child: const Text('Jetzt abgleichen')),
            const PopupMenuItem(value: 'remove', child: Text('Partner entfernen')),
          ],
        ),
        _ => IconButton(tooltip: 'Entfernen', icon: const Icon(Icons.close), onPressed: () => sync.remove(c)),
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}

/// Shown above all tabs: recognised shared hikes waiting for a yes/no, and transfer progress.
class PartnerBanner extends ConsumerWidget {
  const PartnerBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(partnerSyncProvider);
    final tracks = {for (final t in ref.watch(tracksProvider).value ?? const []) t.id: t};
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final hike = sync.pending.firstOrNull;
        final progress = sync.progress;
        if (hike == null && progress == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Material(
          color: theme.colorScheme.secondaryContainer,
          child: SafeArea(
            bottom: false,
            child: hike == null
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    child: Row(
                      children: [
                        const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2)),
                        const SizedBox(width: 12),
                        Expanded(child: Text(progress!)),
                      ],
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.people_alt_outlined),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Gemeinsame Wanderung mit ${hike.contact.name} erkannt: '
                                '${tracks[hike.match.mine.id]?.name ?? formatDate(hike.match.mine.startedAt)}'
                                '${hike.match.theirs != null ? ', 1 Strecke' : ''}'
                                '${hike.match.photos.isNotEmpty ? ', ${hike.match.photos.length} Fotos' : ''}',
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (sync.pending.length > 1)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Text('+${sync.pending.length - 1} weitere', style: theme.textTheme.bodySmall),
                              ),
                            TextButton(onPressed: () => sync.decide(hike, accept: false), child: const Text('Nein')),
                            FilledButton(
                              onPressed: () => sync.decide(hike, accept: true),
                              child: const Text('Übernehmen'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }
}
