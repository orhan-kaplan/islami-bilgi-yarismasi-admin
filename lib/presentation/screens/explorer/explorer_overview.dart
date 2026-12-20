import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/content_state.dart';
import '../../providers/content_providers.dart';
import '../../providers/history_providers.dart';
import 'content_explorer_screen.dart';

typedef _Entry = ({Object value, String title, SelectedItem item});

/// Permanent IDs let us resolve edited questions at their current list position.
/// The history is already cleared on import/reload and follows undo and redo.
Map<(String, int), _Entry> _entries(ContentState state) {
  return {
    for (final s in state.series)
      ('Series', s.id): (
        value: s,
        title: s.name,
        item: SelectedSeries(seriesId: s.id),
      ),
    for (final b in state.books)
      ('Book', b.id): (
        value: b,
        title: b.title,
        item: SelectedBook(bookId: b.id),
      ),
    for (final file in state.contentFiles.entries)
      for (final level in file.value) ...{
        for (final (index, q) in level.questions.indexed)
          if (q.id != null)
            ('Question', q.id!): (
              value: q,
              title: q.questionText,
              item: SelectedQuestion(
                contentFile: file.key,
                levelId: level.id,
                questionIndex: index,
              ),
            ),
        ('Level', level.id): (
          value: level.copyWith(questions: const []),
          title: level.title,
          item: SelectedLevel(contentFile: file.key, levelId: level.id),
        ),
      },
  };
}

final _recentEditsProvider = Provider.autoDispose((ref) {
  final history = ref.watch(historyProvider).undoStack;
  final recent = <(String, int), _Entry>{};
  if (history.isEmpty) return recent;
  final current = _entries(ref.watch(contentStateProvider));
  for (final snapshot in history.reversed) {
    final before = _entries(snapshot);
    for (final key in current.keys) {
      if (recent.containsKey(key)) continue;
      final entry = current[key]!;
      if (before[key]?.value != entry.value) recent[key] = entry;
      if (recent.length == 5) return recent;
    }
  }
  return recent;
});

class ExplorerOverview extends ConsumerWidget {
  const ExplorerOverview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final series = ref.watch(allSeriesProvider);
    final recent = ref.watch(_recentEditsProvider);
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Select an item to edit',
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'Search for a question or expand the content tree to browse by series, book and level.',
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed: () =>
                        selectExplorerItem(context, ref, CreateSeries()),
                    icon: const Icon(Icons.add),
                    label: const Text('New series'),
                  ),
                  if (series.isNotEmpty)
                    FilledButton.tonalIcon(
                      onPressed: () => selectExplorerItem(
                        context,
                        ref,
                        CreateBook(seriesId: series.first.id),
                      ),
                      icon: const Icon(Icons.book_outlined),
                      label: const Text('New book'),
                    ),
                ],
              ),
              const SizedBox(height: 32),
              Text('Recently edited', style: theme.textTheme.titleMedium),
              const Divider(),
              if (recent.isEmpty)
                const Text('Saved edits from this session will appear here.')
              else
                for (final entry in recent.entries)
                  ListTile(
                    title: Text(
                      entry.value.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text('${entry.key.$1} · #${entry.key.$2}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        selectExplorerItem(context, ref, entry.value.item),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
