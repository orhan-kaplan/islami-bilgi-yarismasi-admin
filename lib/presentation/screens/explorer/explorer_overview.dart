import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/content_providers.dart';
import 'content_explorer_screen.dart';
import 'recent_edits.dart';

class ExplorerOverview extends ConsumerWidget {
  const ExplorerOverview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final series = ref.watch(allSeriesProvider);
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
              RecentlyEditedList(
                onOpen: (item) => selectExplorerItem(context, ref, item),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
