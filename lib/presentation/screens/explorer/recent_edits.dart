import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/content_state.dart';
import '../../../data/services/recent_storage_stub.dart'
    if (dart.library.js_interop) '../../../data/services/recent_storage_web.dart';
import '../../providers/content_providers.dart';
import '../../providers/history_providers.dart';
import 'content_explorer_screen.dart';

typedef ExplorerRecordKey = (String, int);
typedef ExplorerRecord = ({
  Object model,
  String title,
  SelectedItem item,
  String path,
});

/// Resolve permanent IDs against the current tree. Never reuse an array index
/// from a previous edit or navigate to an ambiguous duplicate.
Map<ExplorerRecordKey, ExplorerRecord> explorerRecords(ContentState state) {
  final entries = <ExplorerRecordKey, ExplorerRecord>{};
  final ambiguous = <ExplorerRecordKey>{};
  void add(
    String kind,
    int id,
    Object model,
    String title,
    SelectedItem item,
    String path,
  ) {
    final key = (kind, id);
    if (entries.containsKey(key)) ambiguous.add(key);
    entries[key] = (model: model, title: title, item: item, path: path);
  }

  for (final series in state.series) {
    add(
      'Series',
      series.id,
      series,
      series.name,
      SelectedSeries(seriesId: series.id),
      '',
    );
  }
  for (final book in state.books) {
    add(
      'Book',
      book.id,
      book,
      book.title,
      SelectedBook(bookId: book.id),
      entries[('Series', book.seriesId)]?.title ?? '',
    );
  }
  for (final file in state.contentFiles.entries) {
    for (final level in file.value) {
      final book = entries[('Book', level.bookId)]?.title ?? file.key;
      add(
        'Level',
        level.id,
        level.copyWith(questions: const []),
        level.title,
        SelectedLevel(contentFile: file.key, levelId: level.id),
        book,
      );
      for (final (index, q) in level.questions.indexed) {
        if (q.id == null) continue;
        add(
          'Question',
          q.id!,
          q,
          q.questionText,
          SelectedQuestion(
            contentFile: file.key,
            levelId: level.id,
            questionIndex: index,
          ),
          '$book / ${level.title}',
        );
      }
    }
  }
  entries.removeWhere(
    (key, entry) =>
        ambiguous.contains(key) ||
        (entry.item is SelectedQuestion &&
            ambiguous.contains((
              'Level',
              (entry.item as SelectedQuestion).levelId,
            ))),
  );
  return entries;
}

List<ExplorerRecordKey> _loadKeys() {
  final raw = readRecentIds();
  if (raw == null) return [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return [
        for (final pair in decoded.take(5))
          if (pair case [String type, int id]) (type, id),
      ];
    }
  } on FormatException {
    // Ignore malformed local data.
  }
  return [];
}

class RecentEdits extends StateNotifier<List<ExplorerRecordKey>> {
  RecentEdits(Ref ref) : super(_loadKeys()) {
    ref.listen(contentStateProvider, (before, after) {
      if (before == null) return;
      final history = ref.read(historyProvider);
      // A committed edit pushes the original state before mutating content.
      // Loading a complete project must not mark every item as edited.
      if (history.undoStack.lastOrNull != before &&
          history.redoStack.lastOrNull != before) {
        return;
      }
      final old = explorerRecords(before);
      final current = explorerRecords(after);
      final keys = <ExplorerRecordKey>{
        for (final key in current.keys.toList().reversed)
          if (old[key]?.model != current[key]!.model) key,
        ...state.where(current.containsKey),
      };
      _save(keys.take(5).toList());
    });
  }

  void clear() => _save([]);

  void _save(List<ExplorerRecordKey> keys) {
    state = keys;
    writeRecentIds(
      jsonEncode([
        for (final key in keys) [key.$1, key.$2],
      ]),
    );
  }
}

final recentEditsProvider =
    StateNotifierProvider<RecentEdits, List<ExplorerRecordKey>>(
      RecentEdits.new,
    );

class RecentlyEditedList extends ConsumerWidget {
  const RecentlyEditedList({super.key, required this.onOpen});
  final ValueChanged<SelectedItem> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final keys = ref.watch(recentEditsProvider);
    final records = keys.isEmpty
        ? const <ExplorerRecordKey, ExplorerRecord>{}
        : explorerRecords(ref.watch(contentStateProvider));
    final recent = keys.where(records.containsKey).toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Recently edited', style: Theme.of(context).textTheme.titleMedium),
        const Divider(),
        if (recent.isEmpty)
          const Text('Edit a series, book, level or question to see it here.')
        else
          for (final key in recent)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                records[key]!.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text('${key.$1} · #${key.$2}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => onOpen(records[key]!.item),
            ),
      ],
    );
  }
}
