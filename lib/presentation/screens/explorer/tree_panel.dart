import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/search_providers.dart';
import '../../widgets/tree/content_tree.dart';
import '../../widgets/tree/tree_keyboard.dart';
import 'content_explorer_screen.dart';

/// Left panel of the Content Explorer that wraps the content tree widget.
class TreePanel extends ConsumerStatefulWidget {
  const TreePanel({super.key, required this.onItemSelected, this.selectedItem});

  /// Callback invoked when a tree item is tapped.
  final void Function(SelectedItem item) onItemSelected;

  /// The item currently open in the edit panel, highlighted in the tree.
  final SelectedItem? selectedItem;

  @override
  ConsumerState<TreePanel> createState() => _TreePanelState();
}

class _TreePanelState extends ConsumerState<TreePanel> {
  late final TextEditingController _searchController;
  late final FocusNode _searchFocus;
  final _tree = GlobalKey<TreeKeyboardState>();

  int _searchRevision = 0;

  void _focusResult({required bool open}) {
    final query = _searchController.text.trim();
    ref.read(debouncedSearchQueryProvider.notifier).submit(query);
    // Reopen filtered branches on explicit submission, even when the query
    // hasn't changed since the user manually collapsed an ancestor.
    if (query.isNotEmpty) setState(() => _searchRevision++);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || query != _searchController.text.trim()) return;
      _tree.currentState?.focusFirst(open: open, filtered: query.isNotEmpty);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  KeyEventResult _searchKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _focusResult(open: false);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _focusResult(open: true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void initState() {
    super.initState();
    _searchFocus = ref.read(searchFocusNodeProvider)..onKeyEvent = _searchKey;
    _searchController = TextEditingController(
      text: ref.read(searchQueryProvider),
    );
  }

  @override
  void dispose() {
    if (_searchFocus.onKeyEvent == _searchKey) _searchFocus.onKeyEvent = null;
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final searchQuery = ref.watch(searchQueryProvider);

    // Keep controller in sync when provider is cleared externally (e.g. via
    // keyboard shortcut or programmatic reset).
    if (_searchController.text != searchQuery) {
      _searchController.text = searchQuery;
      _searchController.selection = TextSelection.collapsed(
        offset: searchQuery.length,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: Text(
            'Content',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: TextField(
            controller: _searchController,
            focusNode: _searchFocus,
            decoration: InputDecoration(
              hintText: 'Search...',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear),
                      tooltip: 'Clear search',
                      onPressed: () {
                        _searchController.clear();
                        ref.read(searchQueryProvider.notifier).state = '';
                      },
                    )
                  : null,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 8.0),
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => _focusResult(open: true),
            onChanged: (value) {
              ref.read(searchQueryProvider.notifier).state = value;
            },
          ),
        ),
        const SizedBox(height: 8.0),
        const Divider(height: 1),
        Expanded(
          child: TreeKeyboard(
            key: _tree,
            child: ContentTree(
              key: ValueKey(_searchRevision),
              onItemSelected: widget.onItemSelected,
              selectedItem: widget.selectedItem,
            ),
          ),
        ),
      ],
    );
  }
}
