import 'package:flutter/material.dart';

import '../../../core/constants/validation_rules.dart';
import '../../../core/utils/text_comparison.dart';
import '../../../data/models/question_model.dart';
import 'question_draft_controller.dart';
import 'form_field_sync.dart';

/// Form for creating/editing a multiple choice question.
///
/// Fields: question_text, option_a, option_b, option_c, option_d (all four
/// options required — validator rule 10.21 — and distinct ignoring case and
/// surrounding spaces — rule 10.23), correct_option (A/B/C/D), explanation
/// (optional).
class MultipleChoiceForm extends StatefulWidget {
  const MultipleChoiceForm({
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

  /// Optional controller allowing the parent [QuestionForm] to inspect live draft fields.
  final QuestionDraftController? draftController;

  /// Callback notifying whether form fields differ from [question].
  final ValueChanged<bool>? onDirtyChanged;

  @override
  State<MultipleChoiceForm> createState() => _MultipleChoiceFormState();
}

class _MultipleChoiceFormState extends State<MultipleChoiceForm> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _questionTextController;
  late final TextEditingController _optionAController;
  late final TextEditingController _optionBController;
  late final TextEditingController _optionCController;
  late final TextEditingController _optionDController;
  late final TextEditingController _explanationController;
  late String _correctOption;
  bool _isSyncingFromWidget = false;
  int _externalSyncRevision = 0;

  @override
  void initState() {
    super.initState();
    final q = widget.question;
    _questionTextController = TextEditingController(text: q?.questionText ?? '');
    _optionAController = TextEditingController(text: q?.optionA ?? '');
    _optionBController = TextEditingController(text: q?.optionB ?? '');
    _optionCController = TextEditingController(text: q?.optionC ?? '');
    _optionDController = TextEditingController(text: q?.optionD ?? '');
    _explanationController = TextEditingController(text: q?.explanation ?? '');
    _correctOption = q?.correctOption ?? 'A';

    _questionTextController.addListener(_notifyQuestionTextChanged);
    _optionAController.addListener(_notifyDraftChanged);
    _optionBController.addListener(_notifyDraftChanged);
    _optionCController.addListener(_refreshOptionAvailability);
    _optionDController.addListener(_refreshOptionAvailability);
    _explanationController.addListener(_notifyDraftChanged);
    widget.draftController?.register(_buildDraftQuestion);
  }

  @override
  void didUpdateWidget(covariant MultipleChoiceForm oldWidget) {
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
      syncTextFromModel(_optionAController,
          previous: prev?.optionA ?? '', next: next.optionA, sameRecord: same);
      syncTextFromModel(_optionBController,
          previous: prev?.optionB ?? '', next: next.optionB, sameRecord: same);
      syncTextFromModel(_optionCController,
          previous: prev?.optionC ?? '', next: next.optionC, sameRecord: same);
      syncTextFromModel(_optionDController,
          previous: prev?.optionD ?? '', next: next.optionD, sameRecord: same);
      syncTextFromModel(_explanationController,
          previous: prev?.explanation ?? '', next: next.explanation ?? '', sameRecord: same);
      final correct = syncValueFromModel(
          current: _correctOption,
          previous: prev?.correctOption ?? '',
          next: next.correctOption,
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
          _optionAController.text.isNotEmpty ||
          _optionBController.text.isNotEmpty ||
          _optionCController.text.isNotEmpty ||
          _optionDController.text.isNotEmpty ||
          _explanationController.text.isNotEmpty ||
          _correctOption != 'A';
    }
    return _questionTextController.text != q.questionText ||
        _optionAController.text != q.optionA ||
        _optionBController.text != q.optionB ||
        _optionCController.text != q.optionC ||
        _optionDController.text != q.optionD ||
        _explanationController.text != (q.explanation ?? '') ||
        _correctOption != q.correctOption;
  }

  void _notifyDraftChanged() {
    if (_isSyncingFromWidget) return;
    widget.onDirtyChanged?.call(_computeIsDirty());
  }

  void _refreshOptionAvailability() {
    if (mounted) setState(() {});
    _notifyDraftChanged();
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
    _optionAController.removeListener(_notifyDraftChanged);
    _optionBController.removeListener(_notifyDraftChanged);
    _optionCController.removeListener(_refreshOptionAvailability);
    _optionDController.removeListener(_refreshOptionAvailability);
    _explanationController.removeListener(_notifyDraftChanged);
    _questionTextController.dispose();
    _optionAController.dispose();
    _optionBController.dispose();
    _optionCController.dispose();
    _optionDController.dispose();
    _explanationController.dispose();
    super.dispose();
  }

  QuestionModel _buildDraftQuestion() {
    return QuestionModel(
      id: widget.question?.id,
      questionText: _questionTextController.text.trim(),
      optionA: _optionAController.text.trim(),
      optionB: _optionBController.text.trim(),
      optionC: _optionCController.text.trim(),
      optionD: _optionDController.text.trim(),
      correctOption: _correctOption,
      explanation: _explanationController.text.trim().isEmpty
          ? null
          : _explanationController.text.trim(),
      type: 'multiple_choice',
    );
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;

    widget.onSave(_buildDraftQuestion());
  }

  /// Required, and distinct from the other options under the same
  /// comparison ContentValidator uses (rule 10.23), naming the colliding
  /// options.
  String? _optionValidator(int index, String? value) {
    final letter = 'ABCD'[index];
    if (value == null || value.trim().isEmpty) {
      return 'Option $letter must not be empty';
    }
    final others = duplicatesOf(
      [
        _optionAController.text,
        _optionBController.text,
        _optionCController.text,
        _optionDController.text,
      ],
      index,
      ValidationRules.multipleChoiceOptionMatch,
    );
    if (others.isNotEmpty) {
      final names = others.map((i) => 'Option ${'ABCD'[i]}').join(', ');
      return 'Same as $names (ignoring case) — options must differ';
    }
    return null;
  }

  /// An empty option cannot be the correct answer (ContentValidator 10.18
  /// errors and blocks the content file's save), so the menu greys it out.
  ///
  /// All four options are required fields (10.21) and Save already rejects
  /// an empty one; the greying stays as a hint while C/D are still being
  /// filled in. It is not applied to A/B: A is the initial selection, and a
  /// disabled selected value on a fresh form would only be noise.
  DropdownMenuItem<String> _optionItem(
    String value,
    TextEditingController controller, {
    required bool disableWhenEmpty,
  }) {
    final isEmpty = disableWhenEmpty && controller.text.trim().isEmpty;
    return DropdownMenuItem(
      value: value,
      enabled: !isEmpty,
      child: Text(
        isEmpty ? '$value (empty)' : value,
        style: isEmpty
            ? TextStyle(color: Theme.of(context).disabledColor)
            : null,
      ),
    );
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
          TextFormField(
            controller: _optionAController,
            decoration: const InputDecoration(
              labelText: 'Option A *',
            ),
            validator: (value) => _optionValidator(0, value),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _optionBController,
            decoration: const InputDecoration(
              labelText: 'Option B *',
            ),
            validator: (value) => _optionValidator(1, value),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _optionCController,
            decoration: const InputDecoration(
              labelText: 'Option C *',
            ),
            validator: (value) => _optionValidator(2, value),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _optionDController,
            decoration: const InputDecoration(
              labelText: 'Option D *',
            ),
            validator: (value) => _optionValidator(3, value),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: ValueKey('mc_correct_$_externalSyncRevision'),
            initialValue: const {'A', 'B', 'C', 'D'}.contains(_correctOption)
                ? _correctOption
                : null,
            decoration: const InputDecoration(
              labelText: 'Correct Option *',
            ),
            items: [
              _optionItem('A', _optionAController, disableWhenEmpty: false),
              _optionItem('B', _optionBController, disableWhenEmpty: false),
              _optionItem('C', _optionCController, disableWhenEmpty: true),
              _optionItem('D', _optionDController, disableWhenEmpty: true),
            ],
            onChanged: (value) {
              if (value != null) {
                setState(() => _correctOption = value);
                _notifyDraftChanged();
              }
            },
            validator: (value) {
              if (value == null || !['A', 'B', 'C', 'D'].contains(value)) {
                return 'Correct option must be A, B, C, or D';
              }
              // Making an empty option the correct answer is a 10.18 error
              // that blocks auto-save of the whole content file. The option
              // fields reject it too (10.21); this message names the cause
              // right at the dropdown.
              final target = {
                'A': _optionAController,
                'B': _optionBController,
                'C': _optionCController,
                'D': _optionDController,
              }[value]!;
              if (target.text.trim().isEmpty) {
                return 'Option $value is empty — pick an option that has text';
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
