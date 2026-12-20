import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Delegate navigation to the existing ListTile focus targets. The add buttons
/// stay independently Tab-accessible and keep their own activation behavior.
class TreeKeyboard extends StatefulWidget {
  const TreeKeyboard({super.key, required this.child});
  final Widget child;

  @override
  State<TreeKeyboard> createState() => TreeKeyboardState();
}

class TreeKeyboardState extends State<TreeKeyboard> {
  final _titles = <_TreeTitleState>{};

  // Read each position once. A drag can change the visual order without
  // rebuilding the row states, and a previous search may have reordered them.
  List<_TreeTitleState> get _rows {
    final positions = {
      for (final title in _titles)
        if (title.mounted && title.focus.canRequestFocus)
          title: title.focus.rect.top,
    };
    return positions.keys.toList()
      ..sort((a, b) => positions[a]!.compareTo(positions[b]!));
  }

  void focusFirst({required bool open, required bool filtered}) {
    final rows = _rows;
    final target = filtered
        ? rows.where((r) => r.widget.matches).firstOrNull
        : rows.firstOrNull;
    if (target == null) return;
    target.reveal();
    if (open) target.widget.onEdit();
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent ||
        !const [
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.arrowLeft,
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
        ].contains(key)) {
      return KeyEventResult.ignored;
    }
    final rows = _rows;
    final index = rows.indexWhere((row) => row.focus.hasPrimaryFocus);
    if (index < 0) return KeyEventResult.ignored;
    final row = rows[index];
    final depth = row.widget.depth;
    final branch = depth < 3 ? ExpansibleController.of(row.context) : null;
    if (key == LogicalKeyboardKey.arrowUp) {
      if (index > 0) rows[index - 1].reveal();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      if (index + 1 < rows.length) rows[index + 1].reveal();
    } else if (key == LogicalKeyboardKey.arrowRight) {
      if (branch != null && !branch.isExpanded) {
        branch.expand();
      } else if (index + 1 < rows.length &&
          rows[index + 1].widget.depth > depth) {
        rows[index + 1].reveal();
      }
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      if (branch != null && branch.isExpanded) {
        branch.collapse();
      } else {
        rows
            .take(index)
            .where((other) => other.widget.depth < depth)
            .lastOrNull
            ?.reveal();
      }
    } else if (event is KeyDownEvent) {
      row.widget.onEdit();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    onKeyEvent: _handleKey,
    canRequestFocus: false,
    child: widget.child,
  );
}

class TreeTitle extends StatefulWidget {
  const TreeTitle({
    super.key,
    required this.depth,
    required this.onEdit,
    required this.child,
    this.matches = false,
  });
  final int depth;
  final VoidCallback onEdit;
  final bool matches;
  final Widget child;

  @override
  State<TreeTitle> createState() => _TreeTitleState();
}

class _TreeTitleState extends State<TreeTitle> {
  TreeKeyboardState? _keyboard;
  late FocusNode focus;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    focus = Focus.of(context);
    _keyboard = context.findAncestorStateOfType<TreeKeyboardState>();
    _keyboard?._titles.add(this);
  }

  @override
  void dispose() {
    _keyboard?._titles.remove(this);
    super.dispose();
  }

  void reveal() {
    focus.requestFocus();
    Scrollable.ensureVisible(context, alignment: 0.5);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: widget.onEdit,
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: focus.hasPrimaryFocus
            ? Border.all(color: Theme.of(context).colorScheme.primary, width: 2)
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: widget.child,
      ),
    ),
  );
}
