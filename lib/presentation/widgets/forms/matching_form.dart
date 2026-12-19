import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/validation_rules.dart';
import '../../../core/utils/text_comparison.dart';
import '../../../data/models/question_model.dart';
import 'question_draft_controller.dart';
import 'form_field_sync.dart';

/// Form for creating/editing a matching question.
///
/// Provides four pair inputs (left | right for each option). Both halves are
/// required (validator rule 10.26); left halves must differ from each other
/// and right halves from each other, ignoring case (rule 10.24).
/// Auto-inserts the `|` separator when building the option values.
/// correct_option is always "A".
class MatchingForm extends StatefulWidget {
  const MatchingForm({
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
  State<MatchingForm> createState() => _MatchingFormState();
}

class _MatchingFormState extends State<MatchingForm> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _questionTextController;
  late final TextEditingController _explanationController;

  // Left and right parts for each pair
  late final TextEditingController _leftAController;
  late final TextEditingController _rightAController;
  late final TextEditingController _leftBController;
  late final TextEditingController _rightBController;
  late final TextEditingController _leftCController;
  late final TextEditingController _rightCController;
  late final TextEditingController _leftDController;
  late final TextEditingController _rightDController;
  bool _isSyncingFromWidget = false;

  @override
  void initState() {
    super.initState();
    final q = widget.question;
    _questionTextController = TextEditingController(text: q?.questionText ?? '');
    _explanationController = TextEditingController(text: q?.explanation ?? '');

    final partsA = _splitOption(q?.optionA);
    final partsB = _splitOption(q?.optionB);
    final partsC = _splitOption(q?.optionC);
    final partsD = _splitOption(q?.optionD);

    _leftAController = TextEditingController(text: partsA.$1);
    _rightAController = TextEditingController(text: partsA.$2);
    _leftBController = TextEditingController(text: partsB.$1);
    _rightBController = TextEditingController(text: partsB.$2);
    _leftCController = TextEditingController(text: partsC.$1);
    _rightCController = TextEditingController(text: partsC.$2);
    _leftDController = TextEditingController(text: partsD.$1);
    _rightDController = TextEditingController(text: partsD.$2);

    _questionTextController.addListener(_notifyQuestionTextChanged);
    _explanationController.addListener(_notifyDraftChanged);
    for (final c in [..._leftControllers, ..._rightControllers]) {
      c.addListener(_notifyDraftChanged);
    }
    widget.draftController?.register(_buildDraftQuestion);
  }

  @override
  void didUpdateWidget(covariant MatchingForm oldWidget) {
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
      final prevPairs = [
        _splitOption(prev?.optionA),
        _splitOption(prev?.optionB),
        _splitOption(prev?.optionC),
        _splitOption(prev?.optionD),
      ];
      final pairs = [
        _splitOption(next.optionA),
        _splitOption(next.optionB),
        _splitOption(next.optionC),
        _splitOption(next.optionD),
      ];
      for (var i = 0; i < 4; i++) {
        syncTextFromModel(_leftControllers[i],
            previous: prevPairs[i].$1, next: pairs[i].$1, sameRecord: same);
        syncTextFromModel(_rightControllers[i],
            previous: prevPairs[i].$2, next: pairs[i].$2, sameRecord: same);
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
          _leftControllers.any((c) => c.text.isNotEmpty) ||
          _rightControllers.any((c) => c.text.isNotEmpty);
    }
    return _questionTextController.text != q.questionText ||
        _explanationController.text != (q.explanation ?? '') ||
        _buildOption(_leftAController, _rightAController) != q.optionA ||
        _buildOption(_leftBController, _rightBController) != q.optionB ||
        _buildOption(_leftCController, _rightCController) != q.optionC ||
        _buildOption(_leftDController, _rightDController) != q.optionD;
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

  (String, String) _splitOption(String? option) {
    if (option == null || option.isEmpty) return ('', '');
    final parts = option.split('|');
    if (parts.length >= 2) {
      return (parts[0].trim(), parts.sublist(1).join('|').trim());
    }
    return (option, '');
  }

  @override
  void dispose() {
    widget.draftController?.unregister(_buildDraftQuestion);
    _questionTextController.removeListener(_notifyQuestionTextChanged);
    _explanationController.removeListener(_notifyDraftChanged);
    for (final c in [..._leftControllers, ..._rightControllers]) {
      c.removeListener(_notifyDraftChanged);
    }
    _questionTextController.dispose();
    _explanationController.dispose();
    _leftAController.dispose();
    _rightAController.dispose();
    _leftBController.dispose();
    _rightBController.dispose();
    _leftCController.dispose();
    _rightCController.dispose();
    _leftDController.dispose();
    _rightDController.dispose();
    super.dispose();
  }

  String _buildOption(TextEditingController left, TextEditingController right) {
    return '${left.text.trim()} | ${right.text.trim()}';
  }

  QuestionModel _buildDraftQuestion() {
    return QuestionModel(
      id: widget.question?.id,
      questionText: _questionTextController.text.trim(),
      optionA: _buildOption(_leftAController, _rightAController),
      optionB: _buildOption(_leftBController, _rightBController),
      optionC: _buildOption(_leftCController, _rightCController),
      optionD: _buildOption(_leftDController, _rightDController),
      correctOption: 'A',
      explanation: _explanationController.text.trim().isEmpty
          ? null
          : _explanationController.text.trim(),
      type: 'matching',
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
            'Matching Pairs',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Text(
            'The "|" character separates the two sides and cannot be typed '
            'into a field.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          _buildPairRow(0),
          const SizedBox(height: 8),
          _buildPairRow(1),
          const SizedBox(height: 8),
          _buildPairRow(2),
          const SizedBox(height: 8),
          _buildPairRow(3),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Correct option is always "A" for matching questions.',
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

  List<TextEditingController> get _leftControllers => [
        _leftAController,
        _leftBController,
        _leftCController,
        _leftDController,
      ];

  List<TextEditingController> get _rightControllers => [
        _rightAController,
        _rightBController,
        _rightCController,
        _rightDController,
      ];

  /// Required, and distinct from the same side of the other pairs under the
  /// comparison ContentValidator uses (rule 10.24), naming the colliding
  /// pairs. A left half may equal another pair's right half.
  String? _halfValidator(
    List<TextEditingController> column,
    int index,
    String? value,
  ) {
    if (value == null || value.trim().isEmpty) {
      return 'Required';
    }
    final others = duplicatesOf(
      [for (final c in column) c.text],
      index,
      ValidationRules.matchingHalfMatch,
    );
    if (others.isNotEmpty) {
      final names = others.map((i) => 'Pair ${'ABCD'[i]}').join(', ');
      return 'Same as $names';
    }
    return null;
  }

  Widget _buildPairRow(int index) {
    final label = 'Pair ${'ABCD'[index]}';
    return Row(
      children: [
        Expanded(
          child: TextFormField(
            controller: _leftControllers[index],
            inputFormatters: _pairFormatters,
            decoration: InputDecoration(
              labelText: '$label - Left',
              isDense: true,
            ),
            validator: (value) =>
                _halfValidator(_leftControllers, index, value),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: Text('|'),
        ),
        Expanded(
          child: TextFormField(
            controller: _rightControllers[index],
            inputFormatters: _pairFormatters,
            decoration: InputDecoration(
              labelText: '$label - Right',
              isDense: true,
            ),
            validator: (value) =>
                _halfValidator(_rightControllers, index, value),
          ),
        ),
      ],
    );
  }

  /// `|` sol/sağ ayırıcısı: değerin içinde geçerse kayıt round-trip'te
  /// bölünme noktasını kaydırıp içeriği bozuyordu.
  static final _pairFormatters = [
    FilteringTextInputFormatter.deny('|'),
  ];
}
