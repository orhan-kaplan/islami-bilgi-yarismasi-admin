import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/zip_exporter.dart';
import 'auto_save_providers.dart';
import 'feedback_auto_save_providers.dart';
import 'game_config_auto_save_providers.dart';
import 'validation_providers.dart';
import 'content_providers.dart';

/// Export'u üreten servis. Dashboard bunu doğrudan kurmak yerine buradan
/// okur; hata yolunun test edilebilmesi için tek seam.
final zipExporterProvider = Provider<ZipExporter>((ref) => ZipExporter());

/// Derived provider that computes aggregate counts for the dashboard.
///
/// Returns a map with keys: 'series', 'books', 'levels', 'questions'.
/// - 'series' = state.series.length
/// - 'books' = state.books.length
/// - 'levels' = sum of all levels across all content files
/// - 'questions' = sum of all questions across all levels across all content files
final totalCountsProvider = Provider<Map<String, int>>((ref) {
  final state = ref.watch(contentStateProvider);

  final levelCount =
      state.contentFiles.values.fold<int>(0, (sum, levels) => sum + levels.length);

  final questionCount = state.contentFiles.values.fold<int>(
    0,
    (sum, levels) =>
        sum + levels.fold<int>(0, (lSum, level) => lSum + level.questions.length),
  );

  return {
    'series': state.series.length,
    'books': state.books.length,
    'levels': levelCount,
    'questions': questionCount,
  };
});

/// A loaded baseline is not a successful write. Only successful server
/// transitions update this session's clock.
final lastServerSaveProvider = StateProvider<DateTime?>((ref) {
  void saved() => ref.controller.state = DateTime.now();
  ref.listen(saveStatusProvider, (_, status) {
    if (status == SaveStatus.saved) saved();
  });
  ref.listen(feedbackSaveStatusProvider, (_, status) {
    if (status == FeedbackSaveStatus.saved) saved();
  });
  ref.listen(gameConfigSaveStatusProvider, (_, status) {
    if (status == GameConfigSaveStatus.saved) saved();
  });
  return null;
});

/// Only show a timestamp for a result that covers the current data.
final lastFullValidationProvider = Provider<DateTime?>((ref) {
  ref.watch(allValidationResultsProvider);
  return ref.watch(assetCheckNoticeProvider) == null ? DateTime.now() : null;
});
