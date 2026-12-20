import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/search_engine.dart';
import 'content_providers.dart';

// =============================================================================
// Search Providers
// =============================================================================

/// Holds the current search query string entered by the user.
final searchQueryProvider = StateProvider<String>((ref) => '');

/// How long the query must stay unchanged before the tree is filtered.
const Duration searchDebounce = Duration(milliseconds: 200);

/// [searchQueryProvider] trimmed, and only once typing paused for
/// [searchDebounce]. Clearing the query applies at once.
///
/// Filtering walks every question of every book; doing it on each keystroke
/// made typing in the search box lag on a full content tree.
class DebouncedSearchQuery extends StateNotifier<String> {
  DebouncedSearchQuery(Ref ref)
      : super(ref.read(searchQueryProvider).trim()) {
    ref.listen<String>(searchQueryProvider, (_, next) => _onQuery(next));
  }

  Timer? _timer;

  void _onQuery(String raw) {
    final query = raw.trim();
    _timer?.cancel();
    if (query.isEmpty) {
      state = '';
      return;
    }
    _timer = Timer(searchDebounce, () {
      if (mounted) state = query;
    });
  }

  /// Apply a submitted search immediately so Enter never opens a stale result.
  void submit(String raw) {
    _timer?.cancel();
    state = raw.trim();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

final debouncedSearchQueryProvider =
    StateNotifierProvider<DebouncedSearchQuery, String>(
  (ref) => DebouncedSearchQuery(ref),
);

/// Computes search results by filtering content state with the debounced,
/// trimmed query. Returns null when the query is empty (no filtering applied).
final searchResultProvider = Provider<SearchResult?>((ref) {
  final query = ref.watch(debouncedSearchQueryProvider);
  if (query.isEmpty) return null;
  final state = ref.watch(contentStateProvider);
  return SearchEngine.filter(state, query);
});

/// Provides a FocusNode for the search text field, enabling keyboard shortcut
/// (Ctrl+F) to request focus on the search input.
final searchFocusNodeProvider = Provider<FocusNode>((ref) {
  final node = FocusNode();
  ref.onDispose(() => node.dispose());
  return node;
});
