import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import 'category_icon.dart';

const filterTags = ['Familie', 'Regentag', 'Aussicht', 'Welterbe'];

void showFilterSheet(BuildContext context) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => const FilterSheet(),
    );

class FilterSheet extends ConsumerWidget {
  const FilterSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final region = ref.watch(regionProvider).value;
    if (region == null) return const SizedBox.shrink();
    final f = ref.watch(placeFilterProvider);
    final n = ref.read(placeFilterProvider.notifier);
    final counts = <String, int>{};
    for (final p in region.places) {
      counts[p.cat] = (counts[p.cat] ?? 0) + 1;
    }
    final shown = ref.watch(filteredPlacesProvider).length;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.92,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Row(children: [
            Expanded(child: Text('Was möchtest du sehen?', style: Theme.of(context).textTheme.titleLarge)),
            TextButton(onPressed: n.reset, child: const Text('Zurücksetzen')),
          ]),
          Text('$shown von ${region.places.length} Zielen', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Nur lohnende Ziele'),
            subtitle: const Text('★★ und ★★★ — eigene Ausflüge und sehr lohnende Orte'),
            value: f.topOnly,
            onChanged: n.setTopOnly,
          ),
          const SizedBox(height: 4),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final t in filterTags)
              FilterChip(label: Text(t), selected: f.tags.contains(t), onSelected: (_) => n.toggleTag(t)),
          ]),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: Text('Kategorien', style: Theme.of(context).textTheme.titleSmall)),
            TextButton(
              onPressed: () => n.showOnly(region.categories.map((c) => c.id).toSet(), region.categories.map((c) => c.id)),
              child: const Text('Alle'),
            ),
            TextButton(
              onPressed: () => n.showOnly(const {}, region.categories.map((c) => c.id)),
              child: const Text('Keine'),
            ),
          ]),
          for (final c in region.categories)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              secondary: CategoryIcon(c, size: 32, dimmed: f.hiddenCats.contains(c.id)),
              title: Text(c.name),
              subtitle: Text('${counts[c.id] ?? 0} Ziele'),
              value: !f.hiddenCats.contains(c.id),
              onChanged: (_) => n.toggleCat(c.id),
            ),
        ],
      ),
    );
  }
}
