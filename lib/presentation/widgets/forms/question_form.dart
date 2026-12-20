import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/question_model.dart';
import '../../providers/auto_save_providers.dart';
import '../../providers/duplicate_check_provider.dart';
import '../preview/question_preview_dialog.dart';
import '../shared/confirm_dialog.dart';
import 'matching_form.dart';
import 'multiple_choice_form.dart';
import 'question_draft_controller.dart';
import 'sorting_form.dart';
import 'true_false_form.dart';
import 'form_field_sync.dart';
import '../../providers/id_counters_sync_providers.dart';

/// Delegates to type-specific question form based on selected type.
///
/// Has a type selector dropdown (multiple_choice, true_false, matching, sorting).
/// When type changes, resets the form appropriately.
class QuestionForm extends ConsumerStatefulWidget {
  const QuestionForm({
    super.key,
    this.question,
    required this.onSave,
    this.contentFile,
    this.levelId,
    this.questionIndex,
    this.onDelete,
  });

  /// The question to edit, or null to create a new one.
  final QuestionModel? question;

  /// Callback when the form is saved with a valid question. While a returned
  /// future runs (e.g. an id reservation), further submits are ignored.
  final FutureOr<void> Function(QuestionModel) onSave;

  /// Callback when the question is deleted, or null when deletion is not
  /// available (create mode).
  final VoidCallback? onDelete;

  /// Content file of the current question (for duplicate exclusion).
  final String? contentFile;

  /// Level ID of the current question (for duplicate exclusion).
  final int? levelId;

  /// Index of the current question (for duplicate exclusion).
  final int? questionIndex;

  @override
  ConsumerState<QuestionForm> createState() => _QuestionFormState();
}

class _QuestionFormState extends ConsumerState<QuestionForm> {
  late String _selectedType;
  String _currentQuestionText = '';
  final QuestionDraftController _draftController = QuestionDraftController();
  bool _subFormDirty = false;
  int _externalSyncRevision = 0;
  bool _saving = false;

  /// Passes [question] to [QuestionForm.onSave] unless a save is still
  /// running, so a double submit adds one question, not two.
  Future<void> _handleSave(QuestionModel question) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(question);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static const _typeLabels = {
    'multiple_choice': 'Multiple Choice',
    'true_false': 'True / False',
    'matching': 'Matching',
    'sorting': 'Sorting',
  };

  @override
  void initState() {
    super.initState();
    _selectedType = widget.question?.type ?? 'multiple_choice';
    _currentQuestionText = widget.question?.questionText ?? '';
    // About to issue an id on save: fold in what other writers (a second
    // tab) recorded since the last merge, if that is older than its window.
    // Only when the app already runs the counters sync.
    if (widget.question == null && ref.exists(serverIdCountersSyncProvider)) {
      ref.read(serverIdCountersSyncProvider).refreshIfStale();
    }
  }

  @override
  void didUpdateWidget(covariant QuestionForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.question;
    final prev = oldWidget.question;
    if (next != null && next != prev) {
      // Same rule as the sub-forms (form_field_sync.dart): a different
      // question resets the form; the same question only follows the fields
      // the user has not changed, and the sub-form reports its own dirty
      // state against the new model.
      final same = prev != null && prev.id == next.id;
      final type = syncValueFromModel(
          current: _selectedType,
          previous: prev?.type ?? '',
          next: next.type,
          sameRecord: same);
      if (_selectedType != type) {
        _selectedType = type;
        _externalSyncRevision++;
      }
      _currentQuestionText = syncValueFromModel(
          current: _currentQuestionText,
          previous: prev?.questionText ?? '',
          next: next.questionText,
          sameRecord: same);
      if (!same) _subFormDirty = false;
    }
  }

  void _updateFormDirtyFlag() {
    if (!mounted) return;
    final typeChanged =
        widget.question != null && _selectedType != widget.question!.type;
    final dirty = _subFormDirty || typeChanged;
    if (ref.read(formDraftDirtyProvider) != dirty) {
      ref.read(formDraftDirtyProvider.notifier).state = dirty;
    }
  }

  void _onSubFormDirtyChanged(bool isDirty) {
    _subFormDirty = isDirty;
    _updateFormDirtyFlag();
  }

  void _onQuestionTextChanged(String text) {
    if (text != _currentQuestionText) {
      setState(() => _currentQuestionText = text);
    }
  }

  /// Switching the question type resets the sub-form; ask before discarding text.
  Future<void> _changeType(String value) async {
    if (_typeLabels.containsKey(_selectedType) &&
        _currentQuestionText.trim().isNotEmpty) {
      final confirmed = await ConfirmDialog.show(
        context: context,
        title: 'Change question type?',
        message: 'Switching the type clears the fields you filled in for the '
            'current type. Unsaved changes will be lost.',
        confirmLabel: 'Change type',
      );
      if (!confirmed || !mounted) return;
    }

    setState(() {
      _selectedType = value;
      _subFormDirty = false;
      _currentQuestionText = _questionForForm?.questionText ?? '';
    });
    _updateFormDirtyFlag();
  }

  Future<void> _delete() async {
    final confirmed = await ConfirmDialog.show(
      context: context,
      title: 'Delete Question',
      message: 'Are you sure you want to delete this question?',
      confirmLabel: 'Delete',
      isDestructive: true,
    );

    if (!confirmed || !mounted) return;

    widget.onDelete!();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Question deleted')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.question != null ? 'Edit Question' : 'New Question',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              if (widget.question != null)
                IconButton(
                  icon: const Icon(Icons.visibility_outlined),
                  tooltip: 'Preview',
                  onPressed: () {
                    final previewQuestion =
                        _draftController.buildDraft() ?? widget.question!;
                    showQuestionPreviewDialog(
                      context,
                      question: previewQuestion,
                    );
                  },
                ),
              if (widget.question != null && widget.onDelete != null)
                IconButton(
                  icon: const Icon(Icons.delete),
                  color: Theme.of(context).colorScheme.error,
                  tooltip: 'Delete question',
                  onPressed: _delete,
                ),
            ],
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: ValueKey('question_type_$_externalSyncRevision'),
            initialValue: _typeLabels.containsKey(_selectedType) ? _selectedType : null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Question Type',
            ),
            items: _typeLabels.entries
                .map((e) => DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value),
                    ))
                .toList(),
            onChanged: (value) {
              if (value != null && value != _selectedType) {
                _changeType(value);
              }
            },
          ),
          const SizedBox(height: 16),
          _DuplicateWarningBanner(
            questionText: _currentQuestionText,
            excludeContentFile: widget.contentFile,
            excludeLevelId: widget.levelId,
            excludeQuestionIndex: widget.questionIndex,
          ),
          const SizedBox(height: 8),
          // Disabled while a save runs.
          IgnorePointer(ignoring: _saving, child: _buildTypeForm()),
        ],
      ),
    );
  }

  // An unsupported imported type has no active draft. Keep its saved
  // fields available when the editor picks a supported type to repair it.
  QuestionModel? get _questionForForm {
    final source = widget.question;
    if (source == null || source.type == _selectedType) return source;
    return _typeLabels.containsKey(source.type)
        ? null
        : source.copyWith(type: _selectedType);
  }

  Widget _buildTypeForm() {
    final questionForForm = _questionForForm;
    return switch (_selectedType) {
      'multiple_choice' => MultipleChoiceForm(
          key: ValueKey('mc_$_selectedType'),
          question: questionForForm,
          onSave: _handleSave,
          onQuestionTextChanged: _onQuestionTextChanged,
          draftController: _draftController,
          onDirtyChanged: _onSubFormDirtyChanged,
        ),
      'true_false' => TrueFalseForm(
          key: ValueKey('tf_$_selectedType'),
          question: questionForForm,
          onSave: _handleSave,
          onQuestionTextChanged: _onQuestionTextChanged,
          draftController: _draftController,
          onDirtyChanged: _onSubFormDirtyChanged,
        ),
      'matching' => MatchingForm(
          key: ValueKey('match_$_selectedType'),
          question: questionForForm,
          onSave: _handleSave,
          onQuestionTextChanged: _onQuestionTextChanged,
          draftController: _draftController,
          onDirtyChanged: _onSubFormDirtyChanged,
        ),
      'sorting' => SortingForm(
          key: ValueKey('sort_$_selectedType'),
          question: questionForForm,
          onSave: _handleSave,
          onQuestionTextChanged: _onQuestionTextChanged,
          draftController: _draftController,
          onDirtyChanged: _onSubFormDirtyChanged,
        ),
      _ => Text('Unknown question type "$_selectedType". Select a type to edit this question.'),
    };
  }
}

/// Shows an amber warning banner when duplicate questions are detected.
class _DuplicateWarningBanner extends ConsumerWidget {
  const _DuplicateWarningBanner({
    required this.questionText,
    this.excludeContentFile,
    this.excludeLevelId,
    this.excludeQuestionIndex,
  });

  final String questionText;
  final String? excludeContentFile;
  final int? excludeLevelId;
  final int? excludeQuestionIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (questionText.trim().isEmpty) return const SizedBox.shrink();

    final params = DuplicateCheckParams(
      questionText: questionText,
      excludeContentFile: excludeContentFile,
      excludeLevelId: excludeLevelId,
      excludeQuestionIndex: excludeQuestionIndex,
    );

    final locations = ref.watch(duplicateCheckProvider(params));

    if (locations.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.shade900.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.amber.shade700),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.amber.shade400),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'This question already exists elsewhere:',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.amber.shade300,
                  ),
                ),
                const SizedBox(height: 4),
                ...locations.map((loc) => Text(
                      '• $loc',
                      style: TextStyle(color: Colors.amber.shade200),
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
