import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/services/asset_path_utils.dart';
import '../../../data/services/asset_reference_detector.dart';
import '../../../data/services/asset_server_client.dart';
import '../../providers/asset_providers.dart';
import '../../providers/asset_server_providers.dart';
import '../../providers/connectivity_providers.dart';
import '../../providers/content_providers.dart';
import '../../providers/feedback_content_providers.dart';
import '../../../core/constants/asset_server_config.dart';
import 'asset_error_view.dart';
import 'asset_delete_guard.dart';

/// Icons tab for the Assets screen.
///
/// Displays a grid of icon files from the `icons/` directory with image
/// previews, filenames, and Replace/Delete action buttons.
class IconsTab extends ConsumerStatefulWidget {
  const IconsTab({super.key});

  @override
  ConsumerState<IconsTab> createState() => _IconsTabState();
}

class _IconsTabState extends ConsumerState<IconsTab>
    with AutomaticKeepAliveClientMixin {
  int _cacheBuster = DateTime.now().millisecondsSinceEpoch;

  static const _allowedExtensions = ['png', 'jpg', 'jpeg', 'webp', 'ico'];

  @override
  bool get wantKeepAlive => true;

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _invalidateAndRefresh() {
    ref.invalidate(assetListProvider);
    setState(() {
      _cacheBuster = DateTime.now().millisecondsSinceEpoch;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final filesAsync = ref.watch(assetListProvider('icons'));
    final isConnected = ref.watch(isServerConnectedProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: Row(
            children: [
              Text(
                'Icons',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Spacer(),
              OfflineTooltip(
                isConnected: isConnected,
                child: FilledButton.icon(
                  onPressed: isConnected ? _addNewIcon : null,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: const Text('Add New Icon'),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: filesAsync.when(
            data: (entries) {
              final files =
                  entries.where((e) => e.type == 'file').toList();
              if (files.isEmpty) {
                return const Center(
                  child: Text('No icons found'),
                );
              }
              return GridView.builder(
                padding: const EdgeInsets.all(16),
                gridDelegate:
                    const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 220,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.75,
                ),
                itemCount: files.length,
                itemBuilder: (context, index) {
                  return _IconCard(
                    entry: files[index],
                    cacheBuster: _cacheBuster,
                    onReplace: () => _replaceIcon(files[index]),
                    onDelete: () => _deleteIcon(files[index]),
                  );
                },
              );
            },
            loading: () =>
                const Center(child: CircularProgressIndicator()),
            error: (error, _) => AssetErrorView(
              error: error,
              onRetry: () => ref.invalidate(assetListProvider),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _addNewIcon() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: _allowedExtensions,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;

    final file = result.files.first;
    if (file.bytes == null || file.name.isEmpty) return;

    final client = ref.read(assetServerClientProvider);
    final apiPath = 'icons/${file.name}';

    try {
      await client.createFile(apiPath, file.bytes!);
      if (mounted) {
        _invalidateAndRefresh();
        _showMessage('Added ${file.name}');
      }
    } catch (e) {
      _showMessage(assetErrorMessage(e));
    }
  }

  Future<void> _replaceIcon(FileEntry entry) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: _allowedExtensions,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;

    final file = result.files.first;
    if (file.bytes == null) return;

    final client = ref.read(assetServerClientProvider);

    try {
      await client.putFile(entry.path, file.bytes!);
      if (mounted) {
        _invalidateAndRefresh();
        _showMessage('Replaced ${entry.name}');
      }
    } catch (e) {
      _showMessage(assetErrorMessage(e));
    }
  }

  Future<void> _deleteIcon(FileEntry entry) async {
    final contentState = ref.read(contentStateProvider);
    final feedbackState = ref.read(feedbackContentProvider);
    final references = AssetReferenceDetector.findReferences(
      contentState,
      AssetPathUtils.apiPathToAppPath(entry.path),
      feedback: feedbackState,
    );
    if (references.isNotEmpty) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Cannot Delete'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${entry.name} is referenced by the following items:'),
              const SizedBox(height: 8),
              ...references.map(
                (r) => Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 4),
                  child: Text('• ${r.type.name}: ${r.name}'),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    if (!mounted) return;
    final confirmed = await confirmAssetDelete(
      context: context,
      client: ref.read(assetServerClientProvider),
      entry: entry,
      title: 'Delete Icon',
    );
    if (!confirmed) return;

    final client = ref.read(assetServerClientProvider);
    try {
      await client.deleteFile(entry.path);
      if (mounted) {
        _invalidateAndRefresh();
        _showMessage('Deleted ${entry.name}');
      }
    } catch (e) {
      _showMessage(assetErrorMessage(e));
    }
  }
}

/// Card widget displaying an icon thumbnail with filename and actions.
class _IconCard extends StatelessWidget {
  const _IconCard({
    required this.entry,
    required this.cacheBuster,
    required this.onReplace,
    required this.onDelete,
  });

  final FileEntry entry;
  final int cacheBuster;
  final VoidCallback onReplace;
  final VoidCallback onDelete;

  String get _thumbnailUrl =>
      AssetServerConfig.fileUrl(entry.path, cacheBuster: cacheBuster);

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Image.network(
              _thumbnailUrl,
              cacheWidth: 160,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) =>
                  const AssetThumbnailError(),
            ),
          ),
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
              entry.name,
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  icon: const Icon(Icons.swap_horiz, size: 18),
                  tooltip: 'Replace',
                  onPressed: onReplace,
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 18),
                  tooltip: 'Delete',
                  onPressed: onDelete,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
