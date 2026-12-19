import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/series_model.dart';
import '../../providers/auto_save_providers.dart';
import '../../providers/content_providers.dart';
import '../../providers/history_providers.dart';
import '../shared/confirm_dialog.dart';
import '../../../data/models/id_counters.dart';
import 'create_form_id.dart';
import 'form_field_sync.dart';
import '../../providers/id_counters_sync_providers.dart';

/// Form for creating or editing a [SeriesModel].
///
/// When [series] is null, the form is in "create" mode with auto-ID suggestion.
/// When [series] is provided, the form is in "edit" mode.
class SeriesForm extends ConsumerStatefulWidget {
  const SeriesForm({super.key, this.series, this.onDeleted, this.onCreated});

  /// The series to edit, or null to create a new one.
  final SeriesModel? series;

  /// Called after the series is deleted so the caller can clear its selection.
  final VoidCallback? onDeleted;

  /// Called with the new ID after a create, so the caller can switch to the
  /// record's edit form instead of leaving a create form that would add the
  /// same ID again on a second tap.
  final ValueChanged<int>? onCreated;

  @override
  ConsumerState<SeriesForm> createState() => _SeriesFormState();
}

class _SeriesFormState extends ConsumerState<SeriesForm>
    with CreateFormId<SeriesForm> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _idController;
  late final TextEditingController _nameController;
  late final TextEditingController _sortOrderController;
  late final TextEditingController _iconEmojiController;
  late final TextEditingController _descriptionController;
  late bool _isLocked;
  bool _isSyncingFromWidget = false;

  bool get _isEditing => widget.series != null;

  @override
  IdKind get createIdKind => IdKind.series;

  @override
  bool get isCreating => !_isEditing;

  @override
  TextEditingController get createIdController => _idController;

  @override
  void initState() {
    super.initState();
    final series = widget.series;
    final notifier = ref.read(contentStateProvider.notifier);
    // About to issue an id on save: fold in what other writers (a second
    // tab) recorded since the last merge, if that is older than its window.
    // Only when the app already runs the counters sync.
    if (widget.series == null && ref.exists(serverIdCountersSyncProvider)) {
      ref.read(serverIdCountersSyncProvider).refreshIfStale();
    }

    _idController = TextEditingController(
      text: series != null ? series.id.toString() : notifier.nextSeriesId.toString(),
    );
    _nameController = TextEditingController(text: series?.name ?? '');
    final seriesCount = ref.read(contentStateProvider).series.length;
    _sortOrderController = TextEditingController(
      text: series?.sortOrder.toString() ?? '${seriesCount + 1}',
    );
    _iconEmojiController = TextEditingController(text: series?.iconEmoji ?? '');
    _descriptionController = TextEditingController(text: series?.description ?? '');
    _isLocked = series?.isLocked ?? false;
    initCreateFormId();

    _nameController.addListener(_onDraftChanged);
    _iconEmojiController.addListener(_onDraftChanged);
    _descriptionController.addListener(_onDraftChanged);
  }

  @override
  void didUpdateWidget(covariant SeriesForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.series;
    final prev = oldWidget.series;
    if (next != null && next != prev) {
      // Only fields the model changed and the user left alone follow it;
      // see form_field_sync.dart.
      final same = prev != null && prev.id == next.id;
      _isSyncingFromWidget = true;
      syncTextFromModel(_idController,
          previous: '${prev?.id}', next: '${next.id}', sameRecord: same);
      syncTextFromModel(_nameController,
          previous: prev?.name ?? '', next: next.name, sameRecord: same);
      syncTextFromModel(_sortOrderController,
          previous: '${prev?.sortOrder}',
          next: '${next.sortOrder}',
          sameRecord: same);
      syncTextFromModel(_iconEmojiController,
          previous: prev?.iconEmoji ?? '',
          next: next.iconEmoji,
          sameRecord: same);
      syncTextFromModel(_descriptionController,
          previous: prev?.description ?? '',
          next: next.description ?? '',
          sameRecord: same);
      _isLocked = syncValueFromModel(
          current: _isLocked,
          previous: prev?.isLocked ?? false,
          next: next.isLocked,
          sameRecord: same);
      _isSyncingFromWidget = false;
      // The draft is now compared against the new model.
      WidgetsBinding.instance.addPostFrameCallback((_) => _onDraftChanged());
    }
  }

  bool _computeIsDirty() {
    final s = widget.series;
    if (s == null) {
      return _nameController.text.isNotEmpty ||
          _iconEmojiController.text.isNotEmpty ||
          _descriptionController.text.isNotEmpty ||
          _isLocked;
    }
    return _nameController.text != s.name ||
        _iconEmojiController.text != s.iconEmoji ||
        _descriptionController.text != (s.description ?? '') ||
        _isLocked != s.isLocked;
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
    _nameController.removeListener(_onDraftChanged);
    _iconEmojiController.removeListener(_onDraftChanged);
    _descriptionController.removeListener(_onDraftChanged);
    _idController.dispose();
    _nameController.dispose();
    _sortOrderController.dispose();
    _iconEmojiController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  /// Guarded: a second submit while this one runs is ignored.
  Future<void> _save() => guardedSave(_doSave);

  Future<void> _doSave() async {
    if (!_formKey.currentState!.validate()) return;

    final notifier = ref.read(contentStateProvider.notifier);
    // A new series is saved under the id the form shows (reserved on the
    // server when connected; see create_form_id.dart).
    final id = _isEditing ? widget.series!.id : await claimCreateId();
    if (id == null || !mounted) return;

    // Push current state to history before applying the change.
    ref.read(historyProvider.notifier).pushState(ref.read(contentStateProvider));

    final series = SeriesModel(
      id: id,
      name: _nameController.text.trim(),
      sortOrder: int.parse(_sortOrderController.text),
      isLocked: _isLocked,
      iconEmoji: _iconEmojiController.text.trim(),
      description: _descriptionController.text.trim().isEmpty
          ? null
          : _descriptionController.text.trim(),
    );

    final savedId = _isEditing ? series.id : notifier.addSeries(series);
    if (_isEditing) {
      notifier.updateSeries(series);
    }
    ref.read(formDraftDirtyProvider.notifier).state = false;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_isEditing ? 'Series updated' : 'Series created')),
    );

    if (!_isEditing) widget.onCreated?.call(savedId);
  }

  Future<void> _delete() async {
    // Engel önceden biliniyorsa yıkıcı işlem için onay istemek anlamsız:
    // kullanıcı onaylıyor ve hiçbir şey olmuyordu.
    final hasBooks = ref
        .read(contentStateProvider)
        .books
        .any((b) => b.seriesId == widget.series!.id);
    if (hasBooks) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Cannot delete: this series still has books. Delete them first.',
          ),
        ),
      );
      return;
    }

    final confirmed = await ConfirmDialog.show(
      context: context,
      title: 'Delete Series',
      message: 'Are you sure you want to delete this series?',
      confirmLabel: 'Delete',
      isDestructive: true,
    );

    if (!confirmed || !mounted) return;

    // Guard'ı kırmadan dene: kitabı olan seri silinmemeli, aksi halde
    // books.json'daki series_id referansları dangling kalırdı.
    final currentState = ref.read(contentStateProvider);
    final deleted =
        ref.read(contentStateProvider.notifier).deleteSeries(widget.series!.id);

    if (!deleted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Cannot delete: this series still has books. Delete them first.',
          ),
        ),
      );
      return;
    }

    // Silme uygulandıktan sonra geçmişe yaz: guard bloklarsa yığın kirlenmesin.
    ref.read(historyProvider.notifier).pushState(currentState);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Series deleted')),
    );
    widget.onDeleted?.call();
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
                    _isEditing ? 'Edit Series' : 'New Series',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                if (_isEditing)
                  IconButton(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete),
                    color: Theme.of(context).colorScheme.error,
                    tooltip: 'Delete series',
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
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Name *',
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Name must not be empty';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _sortOrderController,
              decoration: const InputDecoration(
                labelText: 'Sort Order',
                helperText: 'Set via drag & drop',
              ),
              keyboardType: TextInputType.number,
              enabled: false,
              validator: (value) {
                if (value == null || value.isEmpty) return 'Sort order is required';
                final order = int.tryParse(value);
                if (order == null || order <= 0) {
                  return 'Sort order must be a positive integer';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              title: const Text('Is Locked'),
              value: _isLocked,
              onChanged: (value) {
                setState(() => _isLocked = value);
                _onDraftChanged();
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _iconEmojiController,
              decoration: const InputDecoration(
                labelText: 'Icon Emoji *',
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Icon emoji must not be empty';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _descriptionController,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
              ),
              maxLines: 3,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: isSaving ? null : _save,
              icon: const Icon(Icons.save),
              label: Text(_isEditing ? 'Update Series' : 'Create Series'),
            ),
          ],
        ),
      ),
    );
  }
}
