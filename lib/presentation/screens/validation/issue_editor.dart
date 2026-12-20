import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../data/services/asset_reference_detector.dart';
import '../../../data/services/content_validator.dart';
import '../../providers/content_providers.dart';
import '../../providers/search_providers.dart';
import '../explorer/content_explorer_screen.dart';
import '../hadiths/hadiths_screen.dart';
import '../rewards/rewards_screen.dart';

final _indexed = RegExp(r'^\$\[(\d+)\](?:\.|$)');
final _level = RegExp(
  r'^\$\.levels\[(\d+)\](?:\.questions\[(\d+)\])?(?:\.\w+)?$',
);

/// Unindexed missing-image warnings are grouped by file and asset, so only
/// offer a shortcut when exactly one record in that file refers to the path.
int? _imageIndex(ValidationIssue issue, Iterable<String?> images) {
  const prefix = 'Asset not found: ';
  if (issue.jsonPath != 'asset_image' || !issue.message.startsWith(prefix)) {
    return null;
  }
  final target = issue.message.substring(prefix.length);
  return images.indexed
      .where(
        (pair) =>
            pair.$2 != null &&
            pair.$2!.isNotEmpty &&
            AssetReferenceDetector.normalizeToAppPath(pair.$2!) == target,
      )
      .singleOrNull
      ?.$1;
}

typedef IssueEditor = ({String tooltip, VoidCallback open});

/// Resolve JSON array offsets against the original file order, never the
/// sorted Explorer tree. An ID collision has no safe ID-based edit target.
IssueEditor? issueEditor(
  BuildContext context,
  WidgetRef ref,
  ValidationIssue issue,
) {
  final state = ref.watch(contentStateProvider);
  final path = issue.jsonPath;
  final file = issue.sourceFile;
  final rawIndex = _indexed.firstMatch(path)?.group(1);
  final index = rawIndex == null ? null : int.tryParse(rawIndex);

  IssueEditor explorer(SelectedItem item) => (
    tooltip: 'Edit in Explorer',
    open: () async {
      if (!await selectExplorerItem(context, ref, item) || !context.mounted) {
        return;
      }
      ref.read(searchQueryProvider.notifier).state = '';
      context.go('/explorer');
    },
  );

  switch (file) {
    case 'series.json':
      if (index == null || index >= state.series.length) return null;
      final id = state.series[index].id;
      if (state.series.where((s) => s.id == id).length != 1) return null;
      return explorer(SelectedSeries(seriesId: id));
    case 'books.json':
      final i =
          index ?? _imageIndex(issue, state.books.map((b) => b.assetImage));
      if (i == null || i >= state.books.length) return null;
      final id = state.books[i].id;
      if (state.books.where((b) => b.id == id).length != 1) return null;
      return explorer(SelectedBook(bookId: id));
    case 'hadiths.json':
      if (index == null || index >= state.hadiths.length) return null;
      return (
        tooltip: 'Edit hadith',
        open: () =>
            HadithsScreen.showEditor(context, ref, index, state.hadiths[index]),
      );
    case 'rewards.json':
      final i =
          index ?? _imageIndex(issue, state.rewards.map((r) => r.assetImage));
      if (i == null || i >= state.rewards.length) return null;
      return (
        tooltip: 'Edit reward',
        open: () => RewardsScreen.showEditor(context, ref, i, state.rewards[i]),
      );
  }

  if (!file.startsWith('content/')) return null;
  final contentFile = file.substring('content/'.length);
  final levels = state.contentFiles[contentFile];
  if (levels == null) return null;
  final match = _level.firstMatch(path);
  final li = match == null
      ? _imageIndex(issue, levels.map((l) => l.assetImage))
      : int.tryParse(match.group(1)!);
  if (li == null || li >= levels.length) return null;
  final level = levels[li];
  if (levels.where((l) => l.id == level.id).length != 1) return null;
  final rawQuestion = match?.group(2);
  if (rawQuestion == null) {
    return explorer(SelectedLevel(contentFile: contentFile, levelId: level.id));
  }
  final qi = int.tryParse(rawQuestion);
  if (qi == null || qi >= level.questions.length) return null;
  return explorer(
    SelectedQuestion(
      contentFile: contentFile,
      levelId: level.id,
      questionIndex: qi,
    ),
  );
}
