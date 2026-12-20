import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/content_state.dart';
import '../../data/models/feedback_models.dart';
import '../../data/services/asset_path_utils.dart';
import '../../data/services/asset_server_client.dart';
import '../../data/services/asset_reference_detector.dart';
import '../../data/services/content_validator.dart';
import 'asset_list_providers.dart';
import 'asset_server_providers.dart';
import 'connectivity_providers.dart';
import 'content_providers.dart';
import 'feedback_content_providers.dart';
import 'game_config_providers.dart';

/// Builds a value-comparable signature of `(sourceFile, jsonPath, appPath)`
/// entries from [ContentState] so text-only edits in questions, hadiths, or
/// titles do not re-trigger directory listing HTTP requests.
String _contentAssetSignature(ContentState state) {
  final entries = <String>{};
  for (final book in state.books) {
    if (book.assetImage.isNotEmpty) {
      final appPath = AssetReferenceDetector.normalizeToAppPath(book.assetImage);
      entries.add('books.json\tasset_image\t$appPath');
    }
  }
  for (final fileEntry in state.contentFiles.entries) {
    for (final level in fileEntry.value) {
      final img = level.assetImage;
      if (img != null && img.isNotEmpty) {
        final appPath = AssetReferenceDetector.normalizeToAppPath(img);
        entries.add('content/${fileEntry.key}\tasset_image\t$appPath');
      }
    }
  }
  for (final reward in state.rewards) {
    if (reward.assetImage.isNotEmpty) {
      final appPath =
          AssetReferenceDetector.normalizeToAppPath(reward.assetImage);
      entries.add('rewards.json\tasset_image\t$appPath');
    }
  }
  final sorted = entries.toList()..sort();
  return sorted.join('\n');
}

/// Value-comparable signature of `(sourceFile, jsonPath, appPath)` entries
/// from [FeedbackContentState.titles].
String _feedbackAssetSignature(FeedbackContentState feedback) {
  final entries = <String>{};
  for (final title in feedback.titles) {
    if (title.profileImage.isNotEmpty) {
      final appPath =
          AssetReferenceDetector.normalizeToAppPath(title.profileImage);
      entries.add('feedback.json\tprofile_image\t$appPath');
    }
  }
  final sorted = entries.toList()..sort();
  return sorted.join('\n');
}

/// Derived provider that runs all validation checks on the current content state.
/// Returns the full list of issues (both errors and warnings).
///
/// Also watches `quiz.lives` from [gameConfigProvider] through
/// [validationLivesProvider] — only that field, and not per keystroke while
/// it is being typed — for the rule that compares levels with lives (11.7). It only produces warnings,
/// so a game config edit never changes which content files may be saved;
/// game_config.json itself is gated by `validateGameConfigData`, not by
/// this list.
final validationResultsProvider = Provider<List<ValidationIssue>>((ref) {
  final state = ref.watch(contentStateProvider);
  final lives = ref.watch(validationLivesProvider);
  return ContentValidator().validateAll(state, lives: lives);
});

/// Whether the Game Config screen's "Lives" field is being edited (focused).
final livesFieldEditingProvider = StateProvider<bool>((ref) => false);

/// `quiz.lives` as seen by [validationResultsProvider].
///
/// Follows [gameConfigProvider] immediately (load, import, undo), except
/// while the Lives field is focused: typing "345" would otherwise run the
/// full content validator for "3", "34" and "345". The field still writes
/// every keystroke to the config, so auto-save and Ctrl/Cmd+S see it; the
/// validator catches up when the field loses focus.
class ValidationLives extends StateNotifier<int> {
  ValidationLives(Ref ref) : super(ref.read(gameConfigProvider).quiz.lives) {
    ref.listen<int>(gameConfigProvider.select((c) => c.quiz.lives),
        (_, next) {
      if (!ref.read(livesFieldEditingProvider)) state = next;
    });
    ref.listen<bool>(livesFieldEditingProvider, (_, editing) {
      if (!editing) state = ref.read(gameConfigProvider).quiz.lives;
    });
  }
}

final validationLivesProvider = StateNotifierProvider<ValidationLives, int>(
  (ref) => ValidationLives(ref),
);

/// A skipped directory is not evidence that an image is present or missing.
/// Keep coverage separate from the issue list used for save gating and scores.
typedef AssetInspection = ({
  List<ValidationIssue> issues,
  List<String> uncheckedDirectories,
});

const _emptyInspection = (
  issues: <ValidationIssue>[],
  uncheckedDirectories: <String>[],
);

final assetInspectionProvider = FutureProvider<AssetInspection>((ref) async {
  final isConnected = ref.watch(isServerConnectedProvider);
  if (!isConnected) return _emptyInspection;

  // Watch value-equal String signatures so text edits without asset path changes
  // never trigger HTTP directory listings.
  final contentSig = ref.watch(
    contentStateProvider.select(_contentAssetSignature),
  );
  final feedbackSig = ref.watch(
    feedbackContentProvider.select(_feedbackAssetSignature),
  );

  final rawLines = <String>[
    if (contentSig.isNotEmpty) ...contentSig.split('\n'),
    if (feedbackSig.isNotEmpty) ...feedbackSig.split('\n'),
  ];
  if (rawLines.isEmpty) return _emptyInspection;

  final references = <({String sourceFile, String jsonPath, String appPath})>[];
  final referencedPaths = <String>{};
  for (final line in rawLines) {
    final parts = line.split('\t');
    if (parts.length == 3) {
      references.add((
        sourceFile: parts[0],
        jsonPath: parts[1],
        appPath: parts[2],
      ));
      referencedPaths.add(parts[2]);
    }
  }

  // Determine unique parent API directories to list.
  final directoriesToList = <String>{};
  for (final appPath in referencedPaths) {
    final dir = _parentDirectory(appPath);
    if (dir != null) {
      directoriesToList.add(dir);
    }
  }

  // List all referenced directories in parallel, through [assetListProvider]
  // (watched before the first await): the asset tabs and image pickers
  // invalidate it after an upload or delete, which re-runs this check without
  // a content edit.
  final listings = {
    for (final dir in directoriesToList) dir: _listDirectory(ref, dir),
  };
  final existingFiles = <String>{};
  final uncheckedDirectories = <String>{};
  await Future.wait(
    directoriesToList.map((dir) async {
      try {
        final entries = await listings[dir]!;
        for (final entry in entries) {
          existingFiles.add(AssetPathUtils.apiPathToAppPath(entry.path));
        }
      } on AssetServerException catch (e) {
        if (e.statusCode != 404) uncheckedDirectories.add(dir);
      } catch (_) {
        uncheckedDirectories.add(dir);
      }
    }),
  );

  // Emit a warning for EVERY source file referencing a missing asset.
  final issues = <ValidationIssue>[];
  for (final refEntry in references) {
    if (uncheckedDirectories.contains(_parentDirectory(refEntry.appPath))) {
      continue;
    }
    if (!existingFiles.contains(refEntry.appPath)) {
      issues.add(
        ValidationIssue(
          severity: ValidationSeverity.warning,
          sourceFile: refEntry.sourceFile,
          jsonPath: refEntry.jsonPath,
          message: 'Asset not found: ${refEntry.appPath}',
        ),
      );
    }
  }

  return (
    issues: issues,
    uncheckedDirectories: uncheckedDirectories.toList()..sort(),
  );
});

/// Keep the list API for callers that only need warnings.
final missingAssetValidationProvider = FutureProvider<List<ValidationIssue>>(
  (ref) async => (await ref.watch(assetInspectionProvider.future)).issues,
);

enum AssetCheckState { pending, offline, incomplete }

typedef AssetCheckNotice = ({
  AssetCheckState state,
  String message,
  List<String> folders,
});

/// Null means every referenced directory was checked.
final assetCheckNoticeProvider = Provider<AssetCheckNotice?>((ref) {
  if (!ref.watch(isServerConnectedProvider)) {
    return (
      state: AssetCheckState.offline,
      folders: const [],
      message:
          'Asset checks skipped — connect the asset server to verify images.',
    );
  }
  final check = ref.watch(assetInspectionProvider);
  final warnings = ref.watch(missingAssetValidationProvider);
  if (check.isLoading || warnings.isLoading) {
    return (
      state: AssetCheckState.pending,
      folders: const [],
      message: 'Checking assets…',
    );
  }
  if (check.hasError || warnings.hasError) {
    return (
      state: AssetCheckState.incomplete,
      folders: const [],
      message: 'Asset checks incomplete — retry to verify images.',
    );
  }
  final folders = check.requireValue.uncheckedDirectories;
  if (folders.isEmpty) return null;
  return (
    state: AssetCheckState.incomplete,
    message: 'Asset checks incomplete — could not list these folders.',
    folders: folders,
  );
});

void retryAssetChecks(WidgetRef ref) {
  ref.invalidate(assetListProvider);
  ref.invalidate(assetInspectionProvider);
}

/// The listing of [dir] for the missing-asset check.
///
/// A failure (other than 404) cached by an earlier run is not reused: the
/// folder is listed again directly, so a server hiccup does not leave it
/// unchecked until something invalidates the cache. A listing that failed
/// during this run leaves the folder unchecked for this run only.
Future<List<FileEntry>> _listDirectory(Ref ref, String dir) {
  final future = ref.watch(assetListProvider(dir).future);
  // Read, not watched: watching the AsyncValue would re-run the whole check
  // each time a listing finishes loading.
  final cached = ref.read(assetListProvider(dir));
  final error = cached.error;
  final cachedFailure = cached.hasError &&
      !cached.isLoading &&
      !(error is AssetServerException && error.statusCode == 404);
  if (cachedFailure) {
    return ref.read(assetServerClientProvider).listDirectory(dir);
  }
  return future;
}

/// The API_Path directory holding [appPath], matching how the listing index
/// above is keyed.
String? _parentDirectory(String appPath) {
  final apiPath = AssetPathUtils.appPathToApiPath(appPath);
  final lastSlash = apiPath.lastIndexOf('/');
  return lastSlash > 0 ? apiPath.substring(0, lastSlash) : null;
}

/// Combined provider that merges synchronous validation results with
/// async missing asset validation results.
///
/// Returns all issues from both sources. If the async provider is still
/// loading or errored, only synchronous results are returned.
final allValidationResultsProvider = Provider<List<ValidationIssue>>((ref) {
  final syncResults = ref.watch(validationResultsProvider);
  final asyncResults = ref.watch(missingAssetValidationProvider);

  // The asset check re-runs on every content mutation. Dropping its findings
  // while it reloads makes the health score jump on every edit, so keep the
  // last answer until a new one arrives.
  return asyncResults.when(
    skipLoadingOnReload: true,
    data: (missingAssetIssues) => [...syncResults, ...missingAssetIssues],
    loading: () => syncResults,
    error: (_, _) => syncResults,
  );
});

/// Derived provider that filters only error-level issues.
final validationErrorsProvider = Provider<List<ValidationIssue>>((ref) {
  final results = ref.watch(allValidationResultsProvider);
  return results
      .where((issue) => issue.severity == ValidationSeverity.error)
      .toList();
});

/// Derived provider that filters only warning-level issues.
final validationWarningsProvider = Provider<List<ValidationIssue>>((ref) {
  final results = ref.watch(allValidationResultsProvider);
  return results
      .where((issue) => issue.severity == ValidationSeverity.warning)
      .toList();
});

/// Derived provider that computes a health score (0–100) based on validation issues.
///
/// Returns 100.0 if no errors and no warnings.
/// Otherwise: max(0, 100 - (errorCount * 10 + warningCount * 2)), capped at 0–100.
final healthScoreProvider = Provider<double>((ref) {
  final results = ref.watch(allValidationResultsProvider);

  final errorCount =
      results.where((i) => i.severity == ValidationSeverity.error).length;
  final warningCount = results
      .where((i) => i.severity == ValidationSeverity.warning)
      .length;

  if (errorCount == 0 && warningCount == 0) return 100.0;

  final score = 100 - (errorCount * 10 + warningCount * 2);
  return max(0, score).toDouble().clamp(0.0, 100.0);
});
