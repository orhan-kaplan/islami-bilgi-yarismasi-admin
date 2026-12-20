import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/admin_theme.dart';
import '../../../data/models/id_counters.dart';
import '../../providers/auto_save_providers.dart';
import '../../providers/changelog_provider.dart';
import '../../providers/content_providers.dart';
import '../../providers/history_providers.dart';
import '../../providers/search_providers.dart';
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

// The one-pane view can switch panels without destroying an unsaved form.
enum _TreeMode { browse, edit, collapsed }

final _treeModeProvider = StateProvider((ref) => _TreeMode.browse);

void focusExplorerSearch(WidgetRef ref) {
  ref.read(_treeModeProvider.notifier).state = _TreeMode.browse;
  if (!ref.read(searchFocusNodeProvider).canRequestFocus) {
    ref.read(jsonPreviewVisibleProvider.notifier).state = false;
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (ref.context.mounted) ref.read(searchFocusNodeProvider).requestFocus();
  });
  WidgetsBinding.instance.scheduleFrame();
}

void toggleExplorerJson(WidgetRef ref) {
  final preview = ref.read(jsonPreviewVisibleProvider.notifier);
  preview.state = !preview.state;
}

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
  final same = _isSameSelection(ref.read(explorerSelectionProvider), item);

  if (!same && ref.read(formDraftDirtyProvider)) {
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

  if (!same) ref.read(explorerSelectionProvider.notifier).state = item;
  if (ref.read(_treeModeProvider) != _TreeMode.collapsed) {
    ref.read(_treeModeProvider.notifier).state = _TreeMode.edit;
  }
  if (MediaQuery.sizeOf(context).width < 700) {
    ref.read(jsonPreviewVisibleProvider.notifier).state = false;
  }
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

  static const double _minTreeWidth = 280;
  static const double _maxTreeWidth = 600;
  static const double _previewWidth = 300;
  static const double _minEditWidth = 300;
  static const double _dividerWidth = 6;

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

    final currentState = ref.read(contentStateProvider);
    final levels = currentState.contentFiles[selected.contentFile];
    if (levels == null || !levels.any((level) => level.id == selected.levelId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The selected level is no longer available.')),
      );
      return;
    }
    ref.read(historyProvider.notifier).pushState(currentState);
    final added = ref.read(contentStateProvider.notifier).addQuestions(
      selected.contentFile,
      selected.levelId,
      [
        for (final (i, question) in questions.indexed)
          firstId == null ? question : question.copyWith(id: firstId + i),
      ],
    );
    final count = added.length;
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

  @override
  Widget build(BuildContext context) {
    final selectedItem = ref.watch(explorerSelectionProvider);
    final canUndo = ref.watch(canUndoProvider);
    final canRedo = ref.watch(canRedoProvider);
    final isDirty = ref.watch(isDirtyProvider);
    final jsonPreviewVisible = ref.watch(jsonPreviewVisibleProvider);

    final treeMode = ref.watch(_treeModeProvider);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final single = width < 600;
        final sidePreview = jsonPreviewVisible && !single;
        final showTree =
            (!jsonPreviewVisible || width >= 1200) &&
            (single
                ? treeMode == _TreeMode.browse
                : width >= 900 || treeMode != _TreeMode.collapsed);
        final showEditor = !single || (!showTree && !jsonPreviewVisible);
        final treeWidth = single
            ? width
            : _treeWidth
                  .clamp(
                    _minTreeWidth,
                    math.max(
                      _minTreeWidth,
                      width -
                          _minEditWidth -
                          _dividerWidth -
                          (sidePreview ? _previewWidth + 1 : 0),
                    ),
                  )
                  .toDouble();
        final left = showTree && !single ? treeWidth + _dividerWidth : 0.0;
        final right = sidePreview ? _previewWidth + 1 : 0.0;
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
                    final compact =
                        constraints.maxWidth < (isDirty ? 960 : 580);
                    final warning = context.adminColors.warning;
                    final tiny = constraints.maxWidth < 300;
                    return Row(
                      children: [
                        if ((!single || !showTree || selectedItem != null) &&
                            (width < 900 ||
                                (jsonPreviewVisible && width < 1200)))
                          IconButton(
                            tooltip: showTree
                                ? (single ? 'Show editor' : 'Hide content tree')
                                : 'Show content tree',
                            icon: Icon(
                              showTree
                                  ? (single
                                        ? Icons.edit_outlined
                                        : Icons.menu_open)
                                  : Icons.account_tree_outlined,
                            ),
                            onPressed: () {
                              ref
                                      .read(jsonPreviewVisibleProvider.notifier)
                                      .state =
                                  false;
                              ref
                                  .read(_treeModeProvider.notifier)
                                  .state = showTree
                                  ? (single
                                        ? _TreeMode.edit
                                        : _TreeMode.collapsed)
                                  : _TreeMode.browse;
                            },
                          ),
                        IconButton(
                          icon: const Icon(Icons.home_outlined),
                          tooltip: 'Show Explorer overview',
                          onPressed: selectedItem == null && showEditor
                              ? null
                              : () => _onItemSelected(null),
                        ),
                        if (!tiny) ...[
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
                        ] else
                          PopupMenuButton<VoidCallback>(
                            tooltip: 'History',
                            icon: const Icon(Icons.history),
                            onSelected: (action) => action(),
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                enabled: canUndo,
                                value: _handleUndo,
                                child: const Text('Undo'),
                              ),
                              PopupMenuItem(
                                enabled: canRedo,
                                value: _handleRedo,
                                child: const Text('Redo'),
                              ),
                            ],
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
                          onPressed: () => toggleExplorerJson(ref),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            // Keep both panels mounted across breakpoints. Offstage views
            // cannot receive Tab focus, and hidden forms keep their draft.
            Expanded(
              child: Stack(
                children: [
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: 0,
                    width: treeWidth,
                    child: Visibility(
                      visible: showTree,
                      maintainState: true,
                      child: TreePanel(
                        onItemSelected: _onItemSelected,
                        selectedItem: selectedItem,
                      ),
                    ),
                  ),
                  Positioned.fill(
                    left: left,
                    right: right,
                    child: Visibility(
                      visible: showEditor,
                      maintainState: true,
                      child: EditPanel(
                        selectedItem: selectedItem,
                        onDeleted: _onItemDeleted,
                        onCreated: _onItemCreated,
                      ),
                    ),
                  ),
                  if (left > 0)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      left: treeWidth,
                      width: _dividerWidth,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeColumn,
                        child: GestureDetector(
                          onHorizontalDragUpdate: (details) {
                            setState(() {
                              _treeWidth = (treeWidth + details.delta.dx)
                                  .clamp(_minTreeWidth, _maxTreeWidth)
                                  .toDouble();
                            });
                          },
                          child: ColoredBox(
                            color: Theme.of(context).dividerColor,
                          ),
                        ),
                      ),
                    ),
                  if (jsonPreviewVisible)
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      width: single ? width : right,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(
                              color: Theme.of(context).dividerColor,
                            ),
                          ),
                        ),
                        child: JsonPreviewPanel(selectedItem: selectedItem),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
