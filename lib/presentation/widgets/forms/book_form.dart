import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/book_model.dart';
import '../../providers/asset_server_providers.dart';
import '../../providers/auto_save_providers.dart';
import '../../providers/content_providers.dart';
import '../../providers/history_providers.dart';
import '../../screens/assets/asset_error_view.dart';
import '../shared/confirm_dialog.dart';
import 'inline_image_picker.dart';
import '../../../data/models/id_counters.dart';
import 'create_form_id.dart';
import 'form_field_sync.dart';
import '../../providers/id_counters_sync_providers.dart';

/// Form for creating or editing a [BookModel].
///
/// When [book] is null, the form is in "create" mode with auto-ID suggestion.
/// When [book] is provided, the form is in "edit" mode.
class BookForm extends ConsumerStatefulWidget {
  const BookForm({
    super.key,
    this.book,
    this.seriesId,
    this.onDeleted,
    this.onCreated,
  });

  /// The book to edit, or null to create a new one.
  final BookModel? book;

  /// Optional series ID to pre-select when creating a new book.
  final int? seriesId;

  /// Called after the book is deleted so the caller can clear its selection.
  final VoidCallback? onDeleted;

  /// Called with the new ID after a create, so the caller can switch to the
  /// record's edit form instead of leaving a create form that would add the
  /// same ID again on a second tap.
  final ValueChanged<int>? onCreated;

  @override
  ConsumerState<BookForm> createState() => _BookFormState();
}

class _BookFormState extends ConsumerState<BookForm>
    with CreateFormId<BookForm> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _idController;
  late final TextEditingController _titleController;
  late final TextEditingController _descriptionController;
  late String _assetImage;
  late final TextEditingController _bookOrderController;
  late final TextEditingController _contentFileController;
  late int? _selectedSeriesId;
  bool _showAssetImageError = false;
  bool _isSyncingFromWidget = false;
  int _externalSyncRevision = 0;

  bool get _isEditing => widget.book != null;

  @override
  IdKind get createIdKind => IdKind.book;

  @override
  bool get isCreating => !_isEditing;

  @override
  TextEditingController get createIdController => _idController;

  /// A content file still on its `book_<id>.json` default follows the id.
  @override
  void onCreateIdChanged(int from, int to) {
    if (_contentFileController.text.trim() == 'book_$from.json') {
      _contentFileController.text = 'book_$to.json';
    }
  }

  int get _nextOrder => ref
      .read(contentStateProvider)
      .books
      .where((b) => b.seriesId == _selectedSeriesId)
      .length + 1;

  @override
  void initState() {
    super.initState();
    final book = widget.book;
    final notifier = ref.read(contentStateProvider.notifier);
    // About to issue an id on save: fold in what other writers (a second
    // tab) recorded since the last merge, if that is older than its window.
    // Only when the app already runs the counters sync.
    if (widget.book == null && ref.exists(serverIdCountersSyncProvider)) {
      ref.read(serverIdCountersSyncProvider).refreshIfStale();
    }

    _idController = TextEditingController(
      text: book != null ? book.id.toString() : notifier.nextBookId.toString(),
    );
    _titleController = TextEditingController(text: book?.title ?? '');
    _descriptionController = TextEditingController(text: book?.description ?? '');
    _assetImage = book?.assetImage ?? '';
    _selectedSeriesId = book?.seriesId ?? widget.seriesId;
    _bookOrderController = TextEditingController(
      text: (book?.bookOrder ?? _nextOrder).toString(),
    );
    _contentFileController = TextEditingController(
      text: book?.contentFile ?? 'book_${_idController.text}.json',
    );
    initCreateFormId();

    _titleController.addListener(_onDraftChanged);
    _descriptionController.addListener(_onDraftChanged);
  }

  @override
  void didUpdateWidget(covariant BookForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.book;
    final prev = oldWidget.book;
    if (next != null && next != prev) {
      // Only fields the model changed and the user left alone follow it;
      // see form_field_sync.dart.
      final same = prev != null && prev.id == next.id;
      _isSyncingFromWidget = true;
      syncTextFromModel(_idController,
          previous: '${prev?.id}', next: '${next.id}', sameRecord: same);
      syncTextFromModel(_titleController,
          previous: prev?.title ?? '', next: next.title, sameRecord: same);
      syncTextFromModel(_descriptionController,
          previous: prev?.description ?? '',
          next: next.description,
          sameRecord: same);
      syncTextFromModel(_bookOrderController,
          previous: '${prev?.bookOrder}',
          next: '${next.bookOrder}',
          sameRecord: same);
      syncTextFromModel(_contentFileController,
          previous: prev?.contentFile ?? '',
          next: next.contentFile,
          sameRecord: same);
      _assetImage = syncValueFromModel(
          current: _assetImage,
          previous: prev?.assetImage ?? '',
          next: next.assetImage,
          sameRecord: same);
      final seriesId = syncValueFromModel<int?>(
          current: _selectedSeriesId,
          previous: prev?.seriesId,
          next: next.seriesId,
          sameRecord: same);
      if (seriesId != _selectedSeriesId) {
        _selectedSeriesId = seriesId;
        _externalSyncRevision++;
      }
      _isSyncingFromWidget = false;
      // The draft is now compared against the new model.
      WidgetsBinding.instance.addPostFrameCallback((_) => _onDraftChanged());
    }
  }

  bool _computeIsDirty() {
    final b = widget.book;
    if (b == null) {
      return _titleController.text.isNotEmpty ||
          _descriptionController.text.isNotEmpty ||
          _assetImage.isNotEmpty;
    }
    return _titleController.text != b.title ||
        _descriptionController.text != b.description ||
        _assetImage != b.assetImage ||
        _selectedSeriesId != b.seriesId;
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
    _titleController.removeListener(_onDraftChanged);
    _descriptionController.removeListener(_onDraftChanged);
    _idController.dispose();
    _titleController.dispose();
    _descriptionController.dispose();
    _bookOrderController.dispose();
    _contentFileController.dispose();
    super.dispose();
  }

  /// Guarded: a second submit while this one runs is ignored.
  Future<void> _save() => guardedSave(_doSave);

  Future<void> _doSave() async {
    // Zorunlu görselin eksikliği yalnızca snackbar'da görünüyordu: kaydırılmış
    // uzun formda hangi alanın eksik olduğu anlaşılmıyordu.
    final formValid = _formKey.currentState!.validate();
    final imageMissing = _assetImage.isEmpty;
    if (_showAssetImageError != imageMissing) {
      setState(() => _showAssetImageError = imageMissing);
    }
    if (!formValid || imageMissing) return;

    // Captured before the async gap: if the user closes the form while the
    // save runs, context is no longer valid.
    final messenger = ScaffoldMessenger.of(context);

    final notifier = ref.read(contentStateProvider.notifier);
    // A new book is saved under the id the form shows (reserved on the
    // server when connected; see create_form_id.dart). Claiming it moves a
    // `book_<id>.json` default along (onCreateIdChanged).
    final id = _isEditing ? widget.book!.id : await claimCreateId();
    if (id == null || !mounted) return;
    final contentFile = _contentFileController.text.trim();

    // Push current state to history before applying the change.
    ref.read(historyProvider.notifier).pushState(ref.read(contentStateProvider));

    var book = BookModel(
      id: id,
      title: _titleController.text.trim(),
      description: _descriptionController.text.trim(),
      assetImage: _assetImage,
      // Another book may have been added during the ID reservation.
      bookOrder: _isEditing ? int.parse(_bookOrderController.text) : _nextOrder,
      seriesId: _selectedSeriesId!,
      contentFile: contentFile,
    );

    String? bundleProblem;
    if (_isEditing) {
      notifier.updateBook(book);
      ref.read(formDraftDirtyProvider.notifier).state = false;
    } else {
      final savedId = notifier.addBook(book);
      book = ref
          .read(contentStateProvider)
          .books
          .firstWhere((b) => b.id == savedId, orElse: () => book);
      ref.read(formDraftDirtyProvider.notifier).state = false;
      // Create the book's image folder and add it to pubspec.yaml.
      try {
        final client = ref.read(assetServerClientProvider);
        await client.createFolder('images/book_${book.id}');
        bundleProblem = await bundleImageFolder(client, 'book_${book.id}');
      } catch (_) {
        // Non-critical — folder may already exist or server may be offline
      }
    }

    messenger.showSnackBar(
      SnackBar(
        content: Text(_isEditing
            ? 'Book updated'
            : bundleProblem == null
                ? 'Book created'
                : 'Book created, but $bundleProblem'),
      ),
    );

    if (!_isEditing) widget.onCreated?.call(book.id);
  }

  Future<void> _delete() async {
    // Engel önceden biliniyorsa yıkıcı işlem için onay istemek anlamsız:
    // kullanıcı onaylıyor ve hiçbir şey olmuyordu.
    final state = ref.read(contentStateProvider);
    final levels = state.contentFiles[widget.book!.contentFile];
    final hasLevels = levels != null && levels.isNotEmpty;
    final isRewarded =
        state.rewards.any((r) => r.unlockBookId == widget.book!.id);
    if (hasLevels || isRewarded) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            hasLevels
                ? 'Cannot delete: this book still has levels. Delete them '
                    'first.'
                : 'Cannot delete: a reward still unlocks this book. Remove '
                    'that reward first.',
          ),
        ),
      );
      return;
    }

    final confirmed = await ConfirmDialog.show(
      context: context,
      title: 'Delete Book',
      message: 'Are you sure you want to delete this book?',
      confirmLabel: 'Delete',
      isDestructive: true,
    );

    if (!confirmed || !mounted) return;

    // Guard'ı kırmadan dene: level'ı olan ya da bir ödülün açtığı kitap
    // silinirse geride dangling referanslar kalırdı.
    final currentState = ref.read(contentStateProvider);
    final deleted =
        ref.read(contentStateProvider.notifier).deleteBook(widget.book!.id);

    if (!deleted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Cannot delete: this book still has levels, or a reward unlocks '
            'it. Remove those first.',
          ),
        ),
      );
      return;
    }

    // Silme uygulandıktan sonra geçmişe yaz: guard bloklarsa yığın kirlenmesin.
    ref.read(historyProvider.notifier).pushState(currentState);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Book deleted')),
    );
    widget.onDeleted?.call();
  }

  @override
  Widget build(BuildContext context) {
    final allSeries = ref.watch(allSeriesProvider);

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
                    _isEditing ? 'Edit Book' : 'New Book',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                if (_isEditing)
                  IconButton(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete),
                    color: Theme.of(context).colorScheme.error,
                    tooltip: 'Delete book',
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
              onChanged: (value) {
                // Auto-update content file name when ID changes in create mode
                if (!_isEditing && value.isNotEmpty) {
                  _contentFileController.text = 'book_$value.json';
                }
              },
              validator: (value) {
                if (value == null || value.isEmpty) return 'ID is required';
                final id = int.tryParse(value);
                if (id == null || id <= 0) return 'ID must be a positive integer';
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
              controller: _descriptionController,
              decoration: const InputDecoration(
                labelText: 'Description *',
              ),
              maxLines: 3,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Description must not be empty';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                InlineImagePicker(
                  currentAppPath: _assetImage.isEmpty ? null : _assetImage,
                  defaultDirectory: 'images/book_${_idController.text}/',
                  targetFileName: 'book_${_idController.text}',
                  // A new book's folder and cover are named after its id:
                  // claim it first.
                  resolveUploadTarget: _isEditing
                      ? null
                      : () async {
                          final id = await claimCreateId();
                          return id == null
                              ? null
                              : (
                                  directory: 'images/book_$id/',
                                  fileName: 'book_$id',
                                );
                        },
                  onPathChanged: (newPath) {
                    setState(() {
                      _assetImage = newPath;
                      _showAssetImageError = false;
                    });
                    // Also update ContentState immediately if editing.
                    // Validasyondan geçmeden commit etmek boş bir zorunlu
                    // alanı diske yazıp dosyanın kaydını bloklardı.
                    if (_isEditing) {
                      if (!_formKey.currentState!.validate()) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Image uploaded. Fix the highlighted fields and '
                              'press Update Book to apply it.',
                            ),
                          ),
                        );
                        return;
                      }
                      ref.read(historyProvider.notifier).pushState(
                        ref.read(contentStateProvider),
                      );
                      final notifier = ref.read(contentStateProvider.notifier);
                      final updated = BookModel(
                        id: int.parse(_idController.text),
                        title: _titleController.text.trim(),
                        description: _descriptionController.text.trim(),
                        assetImage: newPath,
                        bookOrder: int.parse(_bookOrderController.text),
                        seriesId: _selectedSeriesId!,
                        contentFile: _contentFileController.text.trim(),
                      );
                      notifier.updateBook(updated);
                    }
                  },
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _assetImage.isEmpty
                            ? 'No image selected'
                            : _assetImage,
                        style: Theme.of(context).textTheme.bodySmall,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                      ),
                      if (_showAssetImageError)
                        Padding(
                          key: const Key('book_asset_image_error'),
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Asset image is required',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color:
                                      Theme.of(context).colorScheme.error,
                                ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _bookOrderController,
              decoration: const InputDecoration(
                labelText: 'Book Order',
                helperText: 'Set via drag & drop',
              ),
              keyboardType: TextInputType.number,
              enabled: false,
              validator: (value) {
                if (value == null || value.isEmpty) return 'Book order is required';
                final order = int.tryParse(value);
                if (order == null || order <= 0) {
                  return 'Book order must be a positive integer';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              key: ValueKey('book_series_$_externalSyncRevision'),
              // A missing series is one reason the editor opens from Validation.
              initialValue: allSeries
                  .where((s) => s.id == _selectedSeriesId)
                  .singleOrNull?.id,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Series *',
              ),
              items: allSeries
                  .map((s) => DropdownMenuItem(
                        value: s.id,
                        child: Text(s.name, overflow: TextOverflow.ellipsis),
                      ))
                  .toList(),
              onChanged: (value) {
                setState(() {
                  _selectedSeriesId = value;
                  if (!_isEditing) _bookOrderController.text = '$_nextOrder';
                });
                _onDraftChanged();
              },
              validator: (value) {
                if (value == null) return 'Series must be selected';
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _contentFileController,
              decoration: InputDecoration(
                labelText: 'Content File',
                helperText: _isEditing ? null : 'Auto-generated from Book ID',
              ),
              enabled: _isEditing,
              readOnly: true,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Content file must not be empty';
                }
                return null;
              },
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: isSaving ? null : _save,
              icon: const Icon(Icons.save),
              label: Text(_isEditing ? 'Update Book' : 'Create Book'),
            ),
          ],
        ),
      ),
    );
  }
}
