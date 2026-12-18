import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/book_model.dart';
import '../../providers/asset_server_providers.dart';
import '../../providers/auto_save_providers.dart';
import '../../providers/content_providers.dart';
import '../../providers/history_providers.dart';
import '../shared/confirm_dialog.dart';
import 'inline_image_picker.dart';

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

class _BookFormState extends ConsumerState<BookForm> {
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
  void initState() {
    super.initState();
    final book = widget.book;
    final notifier = ref.read(contentStateProvider.notifier);

    _idController = TextEditingController(
      text: book != null ? book.id.toString() : notifier.nextBookId.toString(),
    );
    _titleController = TextEditingController(text: book?.title ?? '');
    _descriptionController = TextEditingController(text: book?.description ?? '');
    _assetImage = book?.assetImage ?? '';
    final seriesBookCount = ref
        .read(contentStateProvider)
        .books
        .where((b) => b.seriesId == widget.seriesId)
        .length;
    _bookOrderController = TextEditingController(
      text: book?.bookOrder.toString() ?? '${seriesBookCount + 1}',
    );
    _contentFileController = TextEditingController(
      text: book?.contentFile ?? 'book_${_idController.text}.json',
    );
    _selectedSeriesId = book?.seriesId ?? widget.seriesId;

    _titleController.addListener(_onDraftChanged);
    _descriptionController.addListener(_onDraftChanged);
  }

  @override
  void didUpdateWidget(covariant BookForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.book;
    if (next != null && next != oldWidget.book) {
      _isSyncingFromWidget = true;
      if (_idController.text != next.id.toString()) {
        _idController.text = next.id.toString();
      }
      if (_titleController.text != next.title) {
        _titleController.text = next.title;
      }
      if (_descriptionController.text != next.description) {
        _descriptionController.text = next.description;
      }
      if (_bookOrderController.text != next.bookOrder.toString()) {
        _bookOrderController.text = next.bookOrder.toString();
      }
      if (_contentFileController.text != next.contentFile) {
        _contentFileController.text = next.contentFile;
      }
      _assetImage = next.assetImage;
      if (_selectedSeriesId != next.seriesId) {
        _selectedSeriesId = next.seriesId;
        _externalSyncRevision++;
      }
      _isSyncingFromWidget = false;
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

  void _save() async {
    // Zorunlu görselin eksikliği yalnızca snackbar'da görünüyordu: kaydırılmış
    // uzun formda hangi alanın eksik olduğu anlaşılmıyordu.
    final formValid = _formKey.currentState!.validate();
    final imageMissing = _assetImage.isEmpty;
    if (_showAssetImageError != imageMissing) {
      setState(() => _showAssetImageError = imageMissing);
    }
    if (!formValid || imageMissing) return;

    // Push current state to history before applying the change.
    ref.read(historyProvider.notifier).pushState(ref.read(contentStateProvider));

    // Async gap'ten önce yakalanır: kullanıcı kayıt sürerken formu kapatırsa
    // context geçersiz olur ve ScaffoldMessenger.of(context) fırlatır.
    final messenger = ScaffoldMessenger.of(context);

    final notifier = ref.read(contentStateProvider.notifier);
    final book = BookModel(
      id: int.parse(_idController.text),
      title: _titleController.text.trim(),
      description: _descriptionController.text.trim(),
      assetImage: _assetImage,
      bookOrder: int.parse(_bookOrderController.text),
      seriesId: _selectedSeriesId!,
      contentFile: _contentFileController.text.trim(),
    );

    if (_isEditing) {
      notifier.updateBook(book);
      ref.read(formDraftDirtyProvider.notifier).state = false;
    } else {
      notifier.addBook(book);
      ref.read(formDraftDirtyProvider.notifier).state = false;
      // Create the book's image folder and sync pubspec.yaml
      try {
        final client = ref.read(assetServerClientProvider);
        await client.createFolder('images/book_${book.id}');
        await client.syncPubspec();
      } catch (_) {
        // Non-critical — folder may already exist or server may be offline
      }
    }

    messenger.showSnackBar(
      SnackBar(content: Text(_isEditing ? 'Book updated' : 'Book created')),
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
              initialValue: _selectedSeriesId,
              decoration: const InputDecoration(
                labelText: 'Series *',
              ),
              items: allSeries
                  .map((s) => DropdownMenuItem(
                        value: s.id,
                        child: Text(s.name),
                      ))
                  .toList(),
              onChanged: (value) {
                setState(() => _selectedSeriesId = value);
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
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: Text(_isEditing ? 'Update Book' : 'Create Book'),
            ),
          ],
        ),
      ),
    );
  }
}
