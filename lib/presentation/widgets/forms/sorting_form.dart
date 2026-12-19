import 'package:flutter/material.dart';

import '../../../core/constants/validation_rules.dart';
import '../../../core/utils/text_comparison.dart';
import '../../../data/models/question_model.dart';
import 'question_draft_controller.dart';
import 'form_field_sync.dart';

/// Form for creating/editing a sorting question.
///
/// Provides four ordered items (option_a through option_d), all required and
/// unique (validator rule 10.22 — two items equal after trimming look
/// identical to the player, who then cannot know which one goes where).
/// Auto-sets correct_option to "A".
class SortingForm extends StatefulWidget {
  const SortingForm({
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
  State<SortingForm> createState() => _SortingFormState();
}

class _SortingFormState extends State<SortingForm> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _questionTextController;
  late final TextEditingController _optionAController;
  late final TextEditingController _optionBController;
  late final TextEditingController _optionCController;
  late final TextEditingController _optionDController;
  late final TextEditingController _explanationController;
  bool _isSyncingFromWidget = false;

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

    _questionTextController.addListener(_notifyQuestionTextChanged);
    for (final c in _itemControllers) {
      c.addListener(_notifyDraftChanged);
    }
    _explanationController.addListener(_notifyDraftChanged);
    widget.draftController?.register(_buildDraftQuestion);
  }

  @override
  void didUpdateWidget(covariant SortingForm oldWidget) {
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
          _itemControllers.any((c) => c.text.isNotEmpty) ||
          _explanationController.text.isNotEmpty;
    }
    return _questionTextController.text != q.questionText ||
        _optionAController.text != q.optionA ||
        _optionBController.text != q.optionB ||
        _optionCController.text != q.optionC ||
        _optionDController.text != q.optionD ||
        _explanationController.text != (q.explanation ?? '');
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
    for (final c in _itemControllers) {
      c.removeListener(_notifyDraftChanged);
    }
    _explanationController.removeListener(_notifyDraftChanged);
    _questionTextController.dispose();
    _optionAController.dispose();
    _optionBController.dispose();
    _optionCController.dispose();
    _optionDController.dispose();
    _explanationController.dispose();
    super.dispose();
  }

  List<TextEditingController> get _itemControllers => [
        _optionAController,
        _optionBController,
        _optionCController,
        _optionDController,
      ];

  /// Required, and unique among the four items under the same comparison
  /// ContentValidator uses (rule 10.22), naming the colliding items.
  String? _itemValidator(int index, String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Item must not be empty';
    }
    final others = duplicatesOf(
      [for (final c in _itemControllers) c.text],
      index,
      ValidationRules.sortingItemMatch,
    );
    if (others.isNotEmpty) {
      final names = others.map((i) => 'Option ${'ABCD'[i]}').join(', ');
      return 'Same item as $names — every item must be unique';
    }
    return null;
  }

  QuestionModel _buildDraftQuestion() {
    return QuestionModel(
      id: widget.question?.id,
      questionText: _questionTextController.text.trim(),
      optionA: _optionAController.text.trim(),
      optionB: _optionBController.text.trim(),
      optionC: _optionCController.text.trim(),
      optionD: _optionDController.text.trim(),
      correctOption: 'A',
      explanation: _explanationController.text.trim().isEmpty
          ? null
          : _explanationController.text.trim(),
      type: 'sorting',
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
          Text(
            'Items in Correct Order',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _optionAController,
            decoration: const InputDecoration(
              labelText: '1st Item (Option A) *',
              isDense: true,
            ),
            validator: (value) => _itemValidator(0, value),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _optionBController,
            decoration: const InputDecoration(
              labelText: '2nd Item (Option B) *',
              isDense: true,
            ),
            validator: (value) => _itemValidator(1, value),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _optionCController,
            decoration: const InputDecoration(
              labelText: '3rd Item (Option C) *',
              isDense: true,
            ),
            validator: (value) => _itemValidator(2, value),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _optionDController,
            decoration: const InputDecoration(
              labelText: '4th Item (Option D) *',
              isDense: true,
            ),
            validator: (value) => _itemValidator(3, value),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Correct option is always "A" for sorting questions.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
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
