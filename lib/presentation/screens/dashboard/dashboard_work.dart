import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../data/services/content_file_mapping.dart';
import '../../providers/auto_save_providers.dart';
import '../../providers/content_providers.dart';
import '../../providers/dashboard_providers.dart';
import '../../providers/feedback_auto_save_providers.dart';
import '../../providers/feedback_content_providers.dart';
import '../../providers/game_config_auto_save_providers.dart';
import '../../providers/game_config_providers.dart';
import '../../providers/history_providers.dart';
import '../../providers/search_providers.dart';
import '../../providers/validation_providers.dart';
import '../explorer/content_explorer_screen.dart';
import '../explorer/recent_edits.dart';

Future<void> _open(
  BuildContext context,
  WidgetRef ref,
  SelectedItem item,
) async {
  if (!await selectExplorerItem(context, ref, item) || !context.mounted) return;
  ref.read(searchQueryProvider.notifier).state = '';
  context.go('/explorer');
}

/// The dialog returns a stable identifier, not the question's current index.
Future<void> chooseDashboardRecord(
  BuildContext context,
  WidgetRef ref,
  String label, {
  bool newQuestion = false,
}) async {
  final kind = label == 'Series' ? label : label.substring(0, label.length - 1);
  final records = explorerRecords(
    ref.read(contentStateProvider),
  ).entries.where((entry) => entry.key.$1 == kind).toList();
  var query = '';
  final result = await showDialog<(String, int)>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final matches = records
            .where(
              (entry) =>
                  '${entry.value.path} ${entry.value.title} #${entry.key.$2}'
                      .toLowerCase()
                      .contains(query),
            )
            .toList();
        return AlertDialog(
          title: Text(newQuestion ? 'Choose a level' : 'Browse $label'),
          insetPadding: const EdgeInsets.all(16),
          content: SizedBox(
            width: 560,
            height: 420,
            child: Column(
              children: [
                TextField(
                  autofocus: true,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Search ${label.toLowerCase()}',
                  ),
                  onChanged: (value) =>
                      setState(() => query = value.trim().toLowerCase()),
                  onSubmitted: (_) {
                    if (matches.length == 1) {
                      Navigator.pop(ctx, matches.first.key);
                    }
                  },
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: matches.isEmpty
                      ? Center(
                          child: Text(
                            records.isEmpty
                                ? 'No unique records. Check the validation report.'
                                : 'No matches',
                          ),
                        )
                      : ListView.builder(
                          itemCount: matches.length,
                          itemBuilder: (context, index) {
                            final entry = matches[index];
                            return ListTile(
                              title: Text(
                                entry.value.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                [
                                  '#${entry.key.$2}',
                                  if (entry.value.path.isNotEmpty)
                                    entry.value.path,
                                ].join(' · '),
                              ),
                              onTap: () => Navigator.pop(ctx, entry.key),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    ),
  );
  if (result == null || !context.mounted) return;
  final item = explorerRecords(ref.read(contentStateProvider))[result]?.item;
  if (item == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('This item is no longer available.')),
    );
    return;
  }
  await _open(
    context,
    ref,
    newQuestion && item is SelectedLevel
        ? CreateQuestion(contentFile: item.contentFile, levelId: item.levelId)
        : item,
  );
}

class DashboardActivity extends ConsumerWidget {
  const DashboardActivity({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final baseline = ref.watch(savedBaselineProvider);
    final current = ref.watch(contentStateProvider);
    final draft = ref.watch(formDraftDirtyProvider)
        ? ref.watch(explorerSelectionProvider)
        : null;
    final pending = ref.watch(hasUnsavedWorkProvider);
    final failure = ref.watch(hasSaveErrorProvider);
    ref.watch(feedbackContentProvider);
    ref.watch(gameConfigProvider);
    ref.watch(feedbackSaveStatusProvider);
    ref.watch(gameConfigSaveStatusProvider);
    final files = <String>[
      if (baseline != null && current != baseline)
        ...getChangedFiles(baseline, current),
      if (ref.read(feedbackAutoSaveProvider.notifier).hasPendingChange)
        'data/feedback.json',
      if (ref.read(gameConfigAutoSaveProvider.notifier).hasPendingChange)
        'data/game_config.json',
    ];
    final lastSave = ref.watch(lastServerSaveProvider);
    final lastCheck = ref.watch(lastFullValidationProvider);
    final theme = Theme.of(context);
    final status = files.isNotEmpty
        ? '${files.length} pending ${files.length == 1 ? 'file' : 'files'}'
        : pending
        ? 'Unsaved changes'
        : 'No pending changes';
    String stamp(DateTime? date) {
      if (date == null) return '—';
      final material = MaterialLocalizations.of(context);
      return '${material.formatShortDate(date)} · ${material.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
    }

    Widget row(IconData icon, String name, String value) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Icon(icon, size: 19, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(name)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              style: theme.textTheme.labelLarge,
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
    final missing = ref
        .watch(validationWarningsProvider)
        .where((issue) => issue.message.startsWith('Asset not found: '))
        .map((issue) => issue.message)
        .toSet()
        .length;
    final activity = Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Session activity', style: theme.textTheme.titleMedium),
            const Divider(),
            Row(
              children: [
                Icon(
                  failure
                      ? Icons.error_outline
                      : pending
                      ? Icons.pending_actions
                      : Icons.done_all,
                  size: 20,
                  color: failure
                      ? theme.colorScheme.error
                      : theme.colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(status, style: theme.textTheme.titleSmall),
                ),
              ],
            ),
            if (failure)
              Text(
                'Save failed. Review the save errors.',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            if (draft != null)
              TextButton(
                onPressed: () async {
                  if (!ref.read(formDraftDirtyProvider) ||
                      ref.read(explorerSelectionProvider) != draft) {
                    return;
                  }
                  // Re-select the existing form to foreground the editor without
                  // resetting its draft or the user's current search.
                  if (await selectExplorerItem(context, ref, draft) &&
                      context.mounted) {
                    context.go('/explorer');
                  }
                },
                child: const Text('Resume unsaved form'),
              ),
            for (final file in files.take(3))
              Padding(
                padding: const EdgeInsets.only(left: 30, top: 4),
                child: Text(file, style: theme.textTheme.bodySmall),
              ),
            if (files.length > 3)
              Padding(
                padding: const EdgeInsets.only(left: 30, top: 4),
                child: Text(
                  '+${files.length - 3} more',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            row(Icons.cloud_done_outlined, 'Last server save', stamp(lastSave)),
            row(
              Icons.fact_check_outlined,
              'Last full validation',
              stamp(lastCheck),
            ),
            if (missing > 0 || lastCheck != null)
              row(
                Icons.image_outlined,
                'Missing images',
                lastCheck == null ? 'At least $missing' : '$missing',
              ),
          ],
        ),
      ),
    );
    final recent = Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: RecentlyEditedList(onOpen: (item) => _open(context, ref, item)),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 740
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: activity),
                const SizedBox(width: 12),
                Expanded(child: recent),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [activity, const SizedBox(height: 12), recent],
            ),
    );
  }
}
