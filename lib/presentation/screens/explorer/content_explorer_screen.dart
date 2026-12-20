import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/admin_theme.dart';
import '../../../data/models/id_counters.dart';
import '../../providers/auto_save_providers.dart';
import '../../providers/changelog_provider.dart';
import '../../providers/content_providers.dart';
import '../../providers/history_providers.dart';
import '../../widgets/forms/create_form_id.dart';
import '../../widgets/shared/confirm_dialog.dart';
import 'bulk_add_dialog.dart';
import 'edit_panel.dart';
import 'json_preview_panel.dart';
import 'tree_panel.dart';

// ---------------------------------------------------------------------------
// Selected item types for the Content Explorer master-detail layout.
// ---------------------------------------------------------------------------

/// Represents the currently selected item in the content tree.
sealed class SelectedItem {}

/// A series node is selected.
class SelectedSeries extends SelectedItem {
  final int seriesId;
  SelectedSeries({required this.seriesId});
}

/// A book node is selected.
class SelectedBook extends SelectedItem {
  final int bookId;
  SelectedBook({required this.bookId});
}

/// A level node is selected.
class SelectedLevel extends SelectedItem {
  final String contentFile;
  final int levelId;
  SelectedLevel({required this.contentFile, required this.levelId});
}

/// A question node is selected.
class SelectedQuestion extends SelectedItem {
  final String contentFile;
  final int levelId;
  final int questionIndex;
  SelectedQuestion({
    required this.contentFile,
    required this.levelId,
    required this.questionIndex,
  });
}

/// Triggers an empty SeriesForm in the edit panel (create mode).
class CreateSeries extends SelectedItem {}

/// Triggers an empty BookForm in the edit panel (create mode).
class CreateBook extends SelectedItem {
  final int seriesId;
  CreateBook({required this.seriesId});
}

/// Triggers an empty LevelForm in the edit panel (create mode).
class CreateLevel extends SelectedItem {
  final String contentFile;
  final int bookId;
  CreateLevel({required this.contentFile, required this.bookId});
}

/// Triggers an empty QuestionForm in the edit panel (create mode).
class CreateQuestion extends SelectedItem {
  final String contentFile;
  final int levelId;
  CreateQuestion({required this.contentFile, required this.levelId});
}

// ---------------------------------------------------------------------------
// Content Explorer Screen — master-detail layout.
// ---------------------------------------------------------------------------

final explorerSelectionProvider = StateProvider<SelectedItem?>((ref) => null);

bool _isSameSelection(SelectedItem? a, SelectedItem? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  return switch ((a, b)) {
    (
      SelectedSeries(seriesId: final idA),
      SelectedSeries(seriesId: final idB),
    ) =>
      idA == idB,
    (SelectedBook(bookId: final idA), SelectedBook(bookId: final idB)) =>
      idA == idB,
    (
      SelectedLevel(contentFile: final fA, levelId: final idA),
      SelectedLevel(contentFile: final fB, levelId: final idB),
    ) =>
      fA == fB && idA == idB,
    (
      SelectedQuestion(
        contentFile: final fA,
        levelId: final lA,
        questionIndex: final qA,
      ),
      SelectedQuestion(
        contentFile: final fB,
        levelId: final lB,
        questionIndex: final qB,
      ),
    ) =>
      fA == fB && lA == lB && qA == qB,
    (CreateSeries(), CreateSeries()) => true,
    (CreateBook(seriesId: final sA), CreateBook(seriesId: final sB)) =>
      sA == sB,
    (
      CreateLevel(contentFile: final fA, bookId: final bA),
      CreateLevel(contentFile: final fB, bookId: final bB),
    ) =>
      fA == fB && bA == bB,
    (
      CreateQuestion(contentFile: final fA, levelId: final lA),
      CreateQuestion(contentFile: final fB, levelId: final lB),
    ) =>
      fA == fB && lA == lB,
    _ => false,
  };
}

/// Validation links and tree clicks must respect the same draft guard.
Future<bool> selectExplorerItem(
  BuildContext context,
  WidgetRef ref,
  SelectedItem? item,
) async {
  if (_isSameSelection(ref.read(explorerSelectionProvider), item)) return true;

  if (ref.read(formDraftDirtyProvider)) {
    final discard = await ConfirmDialog.show(
      context: context,
      title: 'Discard unsaved changes?',
      message:
          'You have unsaved changes in the current form. Switching items '
          'will discard them.',
      confirmLabel: 'Discard',
      isDestructive: true,
    );
    if (!discard || !context.mounted) return false;
    ref.read(formDraftDirtyProvider.notifier).state = false;
  }

  ref.read(explorerSelectionProvider.notifier).state = item;
  return true;
}

/// Master-detail layout: left panel (tree, ~300px) + right panel (edit form).
class ContentExplorerScreen extends ConsumerStatefulWidget {
  const ContentExplorerScreen({super.key});

  @override
  ConsumerState<ContentExplorerScreen> createState() =>
      _ContentExplorerScreenState();
}

class _ContentExplorerScreenState extends ConsumerState<ContentExplorerScreen> {
  double _treeWidth = 300;

  static const double _minTreeWidth = 200;
  static const double _maxTreeWidth = 600;
  static const double _jsonPreviewWidth = 300;
  static const double _minJsonPreviewWidth = 180;

  /// Dar pencerede tree + sabit JSON paneli EditPanel'i birkaç piksele
  /// indiriyordu — formun kendi yatay padding'i tek başına 32px.
  static const double _minEditPanelWidth = 300;

  void _onItemSelected(SelectedItem? item) {
    selectExplorerItem(context, ref, item);
  }

  /// Clears selection without prompting after a created item transitions to edit
  /// mode (where save already cleared the draft dirty state).
  void _onItemCreated(SelectedItem item) {
    ref.read(formDraftDirtyProvider.notifier).state = false;
    ref.read(explorerSelectionProvider.notifier).state = item;
  }

  void _onItemDeleted() {
    ref.read(formDraftDirtyProvider.notifier).state = false;
    ref.read(explorerSelectionProvider.notifier).state = null;
  }

  void _handleUndo() {
    final currentState = ref.read(contentStateProvider);
    final restored = ref.read(historyProvider.notifier).undo(currentState);
    if (restored != null) {
      ref.read(formDraftDirtyProvider.notifier).state = false;
      ref.read(contentStateProvider.notifier).importContent(restored);
    }
  }

  void _handleRedo() {
    final currentState = ref.read(contentStateProvider);
    final restored = ref.read(historyProvider.notifier).redo(currentState);
    if (restored != null) {
      ref.read(formDraftDirtyProvider.notifier).state = false;
      ref.read(contentStateProvider.notifier).importContent(restored);
    }
  }

  Future<void> _handleBulkAdd() async {
    final selected = ref.read(explorerSelectionProvider);
    if (selected is! SelectedLevel) return;

    final questions = await showBulkAddDialog(context);
    if (questions == null || questions.isEmpty) return;

    // While connected the whole range of ids is reserved on the server
    // first (one conditional write), so another session cannot commit any of
    // them.
    final int? firstId;
    try {
      firstId = await reserveCreateIds(
        ref,
        IdKind.question,
        count: questions.length,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No questions added: could not reserve new ids on the '
            'asset server ($e)',
          ),
        ),
      );
      return;
    }
    if (!mounted) return;

    // Push history state before adding questions
    final currentState = ref.read(contentStateProvider);
    ref.read(historyProvider.notifier).pushState(currentState);

    // Add each valid question to the selected level
    final contentNotifier = ref.read(contentStateProvider.notifier);
    for (var i = 0; i < questions.length; i++) {
      contentNotifier.addQuestion(
        selected.contentFile,
        selected.levelId,
        firstId == null ? questions[i] : questions[i].copyWith(id: firstId + i),
      );
    }

    if (!mounted) return;
    // Toplu ekleme sessizce bitiyordu: kaç sorunun eklendiği hiçbir yerde
    // yazmıyordu.
    final count = questions.length;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$count question${count == 1 ? '' : 's'} added')),
    );
  }

  void _showChangelogDialog(BuildContext context, WidgetRef ref) {
    final entries = ref.read(changelogProvider);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Changes'),
        content: SizedBox(
          width: 400,
          child: entries.isEmpty
              ? const Text('No changes yet')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: entries.length,
                  itemBuilder: (_, i) {
                    final entry = entries[i];
                    final icon = switch (entry.type) {
                      ChangeType.added => Icons.add_circle_outline,
                      ChangeType.modified => Icons.edit_outlined,
                      ChangeType.removed => Icons.remove_circle_outline,
                    };
                    final color = switch (entry.type) {
                      ChangeType.added => Colors.green,
                      ChangeType.modified => Colors.orange,
                      ChangeType.removed => Colors.red,
                    };
                    return ListTile(
                      leading: Icon(icon, color: color, size: 20),
                      title: Text(entry.description),
                      subtitle: Text(
                        entry.file,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.grey,
                        ),
                      ),
                      dense: true,
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  /// Resolves the side panel widths for [available] pixels, keeping the edit
  /// form usable: the tree gives way first, then the JSON preview.
  (double, double) _panelWidths({
    required double available,
    required bool jsonPreviewVisible,
  }) {
    final dividers = 6.0 + (jsonPreviewVisible ? 1.0 : 0.0);
    var tree = _treeWidth.clamp(_minTreeWidth, _maxTreeWidth);
    var json = jsonPreviewVisible ? _jsonPreviewWidth : 0.0;
    var edit = available - dividers - tree - json;

    if (edit < _minEditPanelWidth) {
      final shrink = math.min(tree - _minTreeWidth, _minEditPanelWidth - edit);
      if (shrink > 0) {
        tree -= shrink;
        edit += shrink;
      }
    }
    if (edit < _minEditPanelWidth && json > 0) {
      final shrink = math.min(
        json - _minJsonPreviewWidth,
        _minEditPanelWidth - edit,
      );
      if (shrink > 0) {
        json -= shrink;
        edit += shrink;
      }
    }

    return (tree, json);
  }

  @override
  Widget build(BuildContext context) {
    final selectedItem = ref.watch(explorerSelectionProvider);
    final canUndo = ref.watch(canUndoProvider);
    final canRedo = ref.watch(canRedoProvider);
    final isDirty = ref.watch(isDirtyProvider);
    final jsonPreviewVisible = ref.watch(jsonPreviewVisibleProvider);

    return Column(
      children: [
        // Toolbar
        Material(
          elevation: 1,
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border(
                bottom: BorderSide(color: Theme.of(context).dividerColor),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < (isDirty ? 920 : 500);
                final warning = context.adminColors.warning;
                return Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.home_outlined),
                      tooltip: 'Show Explorer overview',
                      onPressed: selectedItem == null
                          ? null
                          : () => _onItemSelected(null),
                    ),
                    IconButton(
                      icon: const Icon(Icons.undo),
                      tooltip: 'Undo',
                      onPressed: canUndo ? _handleUndo : null,
                    ),
                    IconButton(
                      icon: const Icon(Icons.redo),
                      tooltip: 'Redo',
                      onPressed: canRedo ? _handleRedo : null,
                    ),
                    if (isDirty && compact)
                      IconButton(
                        tooltip: 'Unsaved changes',
                        onPressed: () => _showChangelogDialog(context, ref),
                        icon: Icon(Icons.history, color: warning),
                      )
                    else if (isDirty) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.circle, size: 10, color: warning),
                      const SizedBox(width: 4),
                      Text(
                        'Unsaved changes',
                        style: TextStyle(fontSize: 12, color: warning),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: () => _showChangelogDialog(context, ref),
                        icon: const Icon(Icons.history, size: 16),
                        label: const Text('Changes'),
                        style: TextButton.styleFrom(
                          foregroundColor: warning,
                          textStyle: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (selectedItem is SelectedLevel)
                      if (compact)
                        IconButton(
                          tooltip: 'Bulk Add Questions',
                          onPressed: _handleBulkAdd,
                          icon: const Icon(Icons.playlist_add),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: FilledButton.icon(
                            onPressed: _handleBulkAdd,
                            icon: const Icon(Icons.playlist_add, size: 18),
                            label: const Text('Bulk Add Questions'),
                          ),
                        ),
                    IconButton(
                      icon: Icon(
                        Icons.data_object,
                        color: jsonPreviewVisible
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                      tooltip: 'Toggle JSON Preview',
                      onPressed: () {
                        ref.read(jsonPreviewVisibleProvider.notifier).state =
                            !jsonPreviewVisible;
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        // Main content area
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final (treeWidth, jsonWidth) = _panelWidths(
                available: constraints.maxWidth,
                jsonPreviewVisible: jsonPreviewVisible,
              );

              return Row(
                children: [
                  SizedBox(
                    width: treeWidth,
                    child: TreePanel(
                      onItemSelected: _onItemSelected,
                      selectedItem: selectedItem,
                    ),
                  ),
                  MouseRegion(
                    cursor: SystemMouseCursors.resizeColumn,
                    child: GestureDetector(
                      onHorizontalDragUpdate: (details) {
                        setState(() {
                          _treeWidth = (treeWidth + details.delta.dx).clamp(
                            _minTreeWidth,
                            _maxTreeWidth,
                          );
                        });
                      },
                      child: Container(
                        width: 6,
                        color: Theme.of(context).dividerColor,
                      ),
                    ),
                  ),
                  Expanded(
                    child: EditPanel(
                      selectedItem: selectedItem,
                      onDeleted: _onItemDeleted,
                      onCreated: _onItemCreated,
                    ),
                  ),
                  if (jsonPreviewVisible) ...[
                    const VerticalDivider(thickness: 1, width: 1),
                    SizedBox(
                      width: jsonWidth,
                      child: JsonPreviewPanel(selectedItem: selectedItem),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
