import 'package:flutter/material.dart';

import '../../../core/constants/validation_rules.dart';
import '../../../data/models/question_model.dart';
import 'question_draft_controller.dart';
import 'form_field_sync.dart';

/// Form for creating/editing a true/false question.
///
/// Pre-fills option_a="Doğru", option_b="Yanlış", auto-sets option_c/d to empty.
/// Restricts correct_option to A or B.
class TrueFalseForm extends StatefulWidget {
  const TrueFalseForm({
    super.key,
    this.question,
    required this.onSave,
    this.onQuestionTextChanged,
    this.draftController,
    this.onDirtyChanged,
  });

  /// The question to edit, or null to create a new one.
  final QuestionModel? question;

  /// Callback when the form is saved with a valid question.
  final ValueChanged<QuestionModel> onSave;

  /// Callback when the question text field changes (for duplicate detection).
  final ValueChanged<String>? onQuestionTextChanged;

  final QuestionDraftController? draftController;
  final ValueChanged<bool>? onDirtyChanged;

  @override
  State<TrueFalseForm> createState() => _TrueFalseFormState();
}

class _TrueFalseFormState extends State<TrueFalseForm> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _questionTextController;
  late final TextEditingController _explanationController;
  late String _correctOption;
  bool _isSyncingFromWidget = false;
  int _externalSyncRevision = 0;

  @override
  void initState() {
    super.initState();
    final q = widget.question;
    _questionTextController = TextEditingController(text: q?.questionText ?? '');
    _explanationController = TextEditingController(text: q?.explanation ?? '');
    _correctOption = (q?.correctOption == 'B') ? 'B' : 'A';

    _questionTextController.addListener(_notifyQuestionTextChanged);
    _explanationController.addListener(_notifyDraftChanged);
    widget.draftController?.register(_buildDraftQuestion);
  }

  @override
  void didUpdateWidget(covariant TrueFalseForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draftController != widget.draftController) {
      oldWidget.draftController?.unregister(_buildDraftQuestion);
      widget.draftController?.register(_buildDraftQuestion);
    }
    final next = widget.question;
    final prev = oldWidget.question;
    if (next != null && next != prev) {
      // Only fields the model changed and the user left alone follow it; a
      // different question (the explorer keys question forms by index, so a
      // reorder can hand this form another question) resets every field.
      final same = prev != null && prev.id == next.id;
      _isSyncingFromWidget = true;
      syncTextFromModel(_questionTextController,
          previous: prev?.questionText ?? '', next: next.questionText, sameRecord: same);
      syncTextFromModel(_explanationController,
          previous: prev?.explanation ?? '', next: next.explanation ?? '', sameRecord: same);
      String option(String? raw) => raw == 'B' ? 'B' : 'A';
      final correct = syncValueFromModel(
          current: _correctOption,
          previous: option(prev?.correctOption),
          next: option(next.correctOption),
          sameRecord: same);
      if (correct != _correctOption) {
        _correctOption = correct;
        _externalSyncRevision++;
      }
      _isSyncingFromWidget = false;
      // The draft is now compared against the new model.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _notifyDraftChanged();
      });
    }
  }

  bool _computeIsDirty() {
    final q = widget.question;
    if (q == null) {
      return _questionTextController.text.isNotEmpty ||
          _explanationController.text.isNotEmpty ||
          _correctOption != 'A';
    }
    final qOpt = (q.correctOption == 'B') ? 'B' : 'A';
    return _questionTextController.text != q.questionText ||
        _explanationController.text != (q.explanation ?? '') ||
        _correctOption != qOpt;
  }

  void _notifyDraftChanged() {
    if (_isSyncingFromWidget) return;
    widget.onDirtyChanged?.call(_computeIsDirty());
  }

  void _notifyQuestionTextChanged() {
    if (_isSyncingFromWidget) return;
    widget.onQuestionTextChanged?.call(_questionTextController.text);
    _notifyDraftChanged();
  }

  @override
  void dispose() {
    widget.draftController?.unregister(_buildDraftQuestion);
    _questionTextController.removeListener(_notifyQuestionTextChanged);
    _explanationController.removeListener(_notifyDraftChanged);
    _questionTextController.dispose();
    _explanationController.dispose();
    super.dispose();
  }

  QuestionModel _buildDraftQuestion() {
    return QuestionModel(
      id: widget.question?.id,
      questionText: _questionTextController.text.trim(),
      optionA: ValidationRules.trueFalseOptionA,
      optionB: ValidationRules.trueFalseOptionB,
      optionC: '',
      optionD: '',
      correctOption: _correctOption,
      explanation: _explanationController.text.trim().isEmpty
          ? null
          : _explanationController.text.trim(),
      type: 'true_false',
    );
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    widget.onSave(_buildDraftQuestion());
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextFormField(
            controller: _questionTextController,
            decoration: const InputDecoration(
              labelText: 'Question Text *',
            ),
            maxLines: 3,
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'Question text must not be empty';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          // Show pre-filled options as read-only info
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Options (auto-filled)',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text('A: Doğru'),
                  const Text('B: Yanlış'),
                  const Text('C: (empty)'),
                  const Text('D: (empty)'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: ValueKey('tf_correct_$_externalSyncRevision'),
            initialValue: _correctOption,
            decoration: const InputDecoration(
              labelText: 'Correct Answer *',
            ),
            items: const [
              DropdownMenuItem(value: 'A', child: Text('A - Doğru')),
              DropdownMenuItem(value: 'B', child: Text('B - Yanlış')),
            ],
            onChanged: (value) {
              if (value != null) {
                setState(() => _correctOption = value);
                _notifyDraftChanged();
              }
            },
            validator: (value) {
              if (value == null || !['A', 'B'].contains(value)) {
                return 'Correct option must be A or B';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _explanationController,
            decoration: const InputDecoration(
              labelText: 'Explanation (optional)',
            ),
            maxLines: 2,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save),
            label: const Text('Save Question'),
          ),
        ],
      ),
    );
  }
}
