import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/level_model.dart';
import '../../providers/auto_save_providers.dart';
import '../../providers/content_providers.dart';
import '../../providers/history_providers.dart';
import '../shared/confirm_dialog.dart';
import '../../../data/models/id_counters.dart';
import 'create_form_id.dart';
import 'form_field_sync.dart';
import 'inline_image_picker.dart';
import '../../providers/id_counters_sync_providers.dart';

/// Form for creating or editing a [LevelModel].
///
/// When [level] is null, the form is in "create" mode with auto-ID suggestion.
/// When [level] is provided, the form is in "edit" mode.
class LevelForm extends ConsumerStatefulWidget {
  const LevelForm({
    super.key,
    required this.contentFile,
    this.level,
    this.bookId,
    this.onDeleted,
    this.onCreated,
  });

  /// The content file this level belongs to.
  final String contentFile;

  /// The level to edit, or null to create a new one.
  final LevelModel? level;

  /// Optional book ID for create mode (used for image directory default).
  final int? bookId;

  /// Called after the level is deleted so the caller can clear its selection.
  final VoidCallback? onDeleted;

  /// Called with the new ID after a create, so the caller can switch to the
  /// record's edit form instead of leaving a create form that would add the
  /// same ID again on a second tap.
  final ValueChanged<int>? onCreated;

  @override
  ConsumerState<LevelForm> createState() => _LevelFormState();
}

class _LevelFormState extends ConsumerState<LevelForm>
    with CreateFormId<LevelForm> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _idController;
  late final TextEditingController _categoryNameController;
  late final TextEditingController _levelOrderController;
  late final TextEditingController _titleController;
  late final TextEditingController _unlockScoreController;
  late String? _assetImage;
  bool _isSyncingFromWidget = false;

  bool get _isEditing => widget.level != null;

  @override
  IdKind get createIdKind => IdKind.level;

  @override
  bool get isCreating => !_isEditing;

  @override
  TextEditingController get createIdController => _idController;

  String get _imageDirectory =>
      'images/book_${widget.level?.bookId ?? widget.bookId ?? 0}/';

  @override
  void initState() {
    super.initState();
    final level = widget.level;
    final notifier = ref.read(contentStateProvider.notifier);
    // About to issue an id on save: fold in what other writers (a second
    // tab) recorded since the last merge, if that is older than its window.
    // Only when the app already runs the counters sync.
    if (widget.level == null && ref.exists(serverIdCountersSyncProvider)) {
      ref.read(serverIdCountersSyncProvider).refreshIfStale();
    }

    _idController = TextEditingController(
      text: level != null ? level.id.toString() : notifier.nextLevelId.toString(),
    );
    _categoryNameController = TextEditingController(
      text: level?.categoryName ?? '',
    );
    final levelCount =
        ref.read(contentStateProvider).contentFiles[widget.contentFile]?.length ??
            0;
    _levelOrderController = TextEditingController(
      text: level?.levelOrder.toString() ?? '${levelCount + 1}',
    );
    _titleController = TextEditingController(text: level?.title ?? '');
    _unlockScoreController = TextEditingController(
      text: level?.unlockScore.toString() ?? '0',
    );
    _assetImage = level?.assetImage;
    initCreateFormId();

    _categoryNameController.addListener(_onDraftChanged);
    _titleController.addListener(_onDraftChanged);
    _unlockScoreController.addListener(_onDraftChanged);
  }

  @override
  void didUpdateWidget(covariant LevelForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.level;
    final prev = oldWidget.level;
    if (next != null && next != prev) {
      // Only fields the model changed and the user left alone follow it;
      // see form_field_sync.dart.
      final same = prev != null && prev.id == next.id;
      _isSyncingFromWidget = true;
      syncTextFromModel(_idController,
          previous: '${prev?.id}', next: '${next.id}', sameRecord: same);
      syncTextFromModel(_categoryNameController,
          previous: prev?.categoryName ?? '',
          next: next.categoryName,
          sameRecord: same);
      syncTextFromModel(_levelOrderController,
          previous: '${prev?.levelOrder}',
          next: '${next.levelOrder}',
          sameRecord: same);
      syncTextFromModel(_titleController,
          previous: prev?.title ?? '', next: next.title, sameRecord: same);
      syncTextFromModel(_unlockScoreController,
          previous: '${prev?.unlockScore}',
          next: '${next.unlockScore}',
          sameRecord: same);
      _assetImage = syncValueFromModel(
          current: _assetImage,
          previous: prev?.assetImage,
          next: next.assetImage,
          sameRecord: same);
      _isSyncingFromWidget = false;
      // The draft is now compared against the new model.
      WidgetsBinding.instance.addPostFrameCallback((_) => _onDraftChanged());
    }
  }

  bool _computeIsDirty() {
    final l = widget.level;
    if (l == null) {
      return _categoryNameController.text.isNotEmpty ||
          _titleController.text.isNotEmpty ||
          (_unlockScoreController.text != '0' &&
              _unlockScoreController.text.isNotEmpty) ||
          (_assetImage != null && _assetImage!.isNotEmpty);
    }
    return _categoryNameController.text != l.categoryName ||
        _titleController.text != l.title ||
        _unlockScoreController.text != l.unlockScore.toString() ||
        _assetImage != l.assetImage;
  }

  void _onDraftChanged() {
    if (_isSyncingFromWidget || !mounted) return;
    final dirty = _computeIsDirty();
    if (ref.read(formDraftDirtyProvider) != dirty) {
      ref.read(formDraftDirtyProvider.notifier).state = dirty;
    }
  }

  @override
  void dispose() {
    _categoryNameController.removeListener(_onDraftChanged);
    _titleController.removeListener(_onDraftChanged);
    _unlockScoreController.removeListener(_onDraftChanged);
    _idController.dispose();
    _categoryNameController.dispose();
    _levelOrderController.dispose();
    _titleController.dispose();
    _unlockScoreController.dispose();
    super.dispose();
  }

  /// Guarded: a second submit while this one runs is ignored.
  Future<void> _save() => guardedSave(_doSave);

  Future<void> _doSave() async {
    if (!_formKey.currentState!.validate()) return;

    final notifier = ref.read(contentStateProvider.notifier);
    // A new level is saved under the id the form shows (reserved on the
    // server when connected; see create_form_id.dart).
    final id = _isEditing ? widget.level!.id : await claimCreateId();
    if (id == null || !mounted) return;

    // Push current state to history before applying the change.
    ref.read(historyProvider.notifier).pushState(ref.read(contentStateProvider));

    final level = LevelModel(
      id: id,
      bookId: widget.level?.bookId ?? widget.bookId ?? 0,
      categoryName: _categoryNameController.text.trim(),
      levelOrder: int.parse(_levelOrderController.text),
      title: _titleController.text.trim(),
      unlockScore: int.parse(_unlockScoreController.text),
      assetImage: _assetImage,
      questions: widget.level?.questions ?? [],
    );

    final savedId =
        _isEditing ? level.id : notifier.addLevel(widget.contentFile, level);
    if (_isEditing) {
      notifier.updateLevel(widget.contentFile, level);
    }
    ref.read(formDraftDirtyProvider.notifier).state = false;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_isEditing ? 'Level updated' : 'Level created')),
    );

    if (!_isEditing) widget.onCreated?.call(savedId);
  }

  Future<void> _delete() async {
    final confirmed = await ConfirmDialog.show(
      context: context,
      title: 'Delete Level',
      message:
          'Are you sure you want to delete this level? All questions within it will be removed.',
      confirmLabel: 'Delete',
      isDestructive: true,
    );

    if (confirmed && mounted) {
      // Push current state to history before applying the delete.
      ref.read(historyProvider.notifier).pushState(ref.read(contentStateProvider));

      final notifier = ref.read(contentStateProvider.notifier);
      notifier.deleteLevel(widget.contentFile, widget.level!.id);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Level deleted')),
      );
      widget.onDeleted?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _isEditing ? 'Edit Level' : 'New Level',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                if (_isEditing)
                  IconButton(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete),
                    color: Theme.of(context).colorScheme.error,
                    tooltip: 'Delete level (cascades to questions)',
                  ),
              ],
            ),
            const SizedBox(height: 24),
            TextFormField(
              controller: _idController,
              decoration: const InputDecoration(
                labelText: 'ID',
                helperText: 'Auto-generated',
              ),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              enabled: false,
              validator: (value) {
                if (value == null || value.isEmpty) return 'ID is required';
                final id = int.tryParse(value);
                if (id == null || id <= 0) return 'ID must be a positive integer';
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _categoryNameController,
              decoration: const InputDecoration(
                labelText: 'Category Name *',
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Category name must not be empty';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _levelOrderController,
              decoration: const InputDecoration(
                labelText: 'Level Order',
                helperText: 'Set via drag & drop',
              ),
              keyboardType: TextInputType.number,
              enabled: false,
              validator: (value) {
                if (value == null || value.isEmpty) return 'Level order is required';
                final order = int.tryParse(value);
                if (order == null || order <= 0) {
                  return 'Level order must be a positive integer';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Title *',
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Title must not be empty';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _unlockScoreController,
              decoration: const InputDecoration(
                labelText: 'Unlock Score',
              ),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              validator: (value) {
                if (value == null || value.isEmpty) return 'Unlock score is required';
                if (int.tryParse(value) == null) return 'Must be a number';
                return null;
              },
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                InlineImagePicker(
                  currentAppPath: _assetImage,
                  defaultDirectory: _imageDirectory,
                  targetFileName: 'level_${_idController.text}',
                  // A new level's image is named after its id: claim it first.
                  resolveUploadTarget: _isEditing
                      ? null
                      : () async {
                          final id = await claimCreateId();
                          return id == null
                              ? null
                              : (
                                  directory: _imageDirectory,
                                  fileName: 'level_$id',
                                );
                        },
                  onPathChanged: (newPath) {
                    setState(() => _assetImage = newPath);
                    // Also update ContentState immediately if editing.
                    // Validasyondan geçmeden commit etmek boş bir zorunlu
                    // alanı diske yazıp dosyanın kaydını bloklardı; boş bir
                    // sayı alanı ise int.parse'ı patlatıyordu.
                    if (_isEditing) {
                      if (!_formKey.currentState!.validate()) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Image uploaded. Fix the highlighted fields and '
                              'press Update Level to apply it.',
                            ),
                          ),
                        );
                        return;
                      }
                      ref.read(historyProvider.notifier).pushState(
                        ref.read(contentStateProvider),
                      );
                      final notifier = ref.read(contentStateProvider.notifier);
                      final updated = LevelModel(
                        id: int.parse(_idController.text),
                        bookId: widget.level!.bookId,
                        categoryName: _categoryNameController.text.trim(),
                        levelOrder: int.parse(_levelOrderController.text),
                        title: _titleController.text.trim(),
                        unlockScore: int.parse(_unlockScoreController.text),
                        assetImage: newPath,
                        questions: widget.level!.questions,
                      );
                      notifier.updateLevel(widget.contentFile, updated);
                    }
                  },
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _assetImage == null || _assetImage!.isEmpty
                        ? 'No image selected (optional)'
                        : _assetImage!,
                    style: Theme.of(context).textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 2,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: isSaving ? null : _save,
              icon: const Icon(Icons.save),
              label: Text(_isEditing ? 'Update Level' : 'Create Level'),
            ),
          ],
        ),
      ),
    );
  }
}
