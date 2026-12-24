import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/services/asset_path_utils.dart';
import '../../../data/services/asset_reference_detector.dart';
import '../../../data/services/asset_server_client.dart';
import '../../providers/asset_list_providers.dart';
import '../../providers/asset_server_providers.dart';
import '../../providers/connectivity_providers.dart';
import '../../providers/content_providers.dart';
import '../../../core/constants/asset_server_config.dart';

/// Where a new upload goes: an API directory and an optional target name
/// (without extension; see [InlineImagePicker.targetFileName]).
typedef UploadTarget = ({String directory, String? fileName});

/// A compact, reusable inline image picker widget for embedding in form rows.
///
/// Displays a thumbnail from the asset server when connected and a path is set,
/// a placeholder icon when no path is set, or the path as text when disconnected.
///
/// On click (when connected): opens a file picker, validates the extension,
/// uploads to the server, and calls [onPathChanged] with the new App_Path.
class InlineImagePicker extends ConsumerStatefulWidget {
  const InlineImagePicker({
    super.key,
    required this.currentAppPath,
    required this.defaultDirectory,
    required this.onPathChanged,
    this.targetFileName,
    this.resolveUploadTarget,
    this.allowedExtensions = const ['png', 'jpg', 'jpeg', 'webp', 'gif'],
  });

  /// The current App_Path for the image (e.g. `assets/images/book_1/cover.webp`).
  /// If null, a placeholder is shown.
  final String? currentAppPath;

  /// The default API directory for new uploads (e.g. `images/rewards/`).
  /// Used when [currentAppPath] is null and a new file is picked.
  final String defaultDirectory;

  /// Callback invoked with the new App_Path after a successful upload.
  final ValueChanged<String> onPathChanged;

  /// If set, the uploaded file will be renamed to this name (with .webp extension).
  /// Example: `book_1` → file saved as `book_1.webp` regardless of original name.
  /// This enforces naming standards.
  final String? targetFileName;

  /// Called after a file was picked and before a NEW file is uploaded (no
  /// [currentAppPath]); its result replaces [defaultDirectory] and
  /// [targetFileName]. Returning `null` cancels the upload.
  ///
  /// Create forms use it to reserve their id before an upload is named after
  /// it, so two sessions cannot both write `level_<id>.webp`.
  final Future<UploadTarget?> Function()? resolveUploadTarget;

  /// Allowed file extensions for the file picker (without dots).
  final List<String> allowedExtensions;

  @override
  ConsumerState<InlineImagePicker> createState() => _InlineImagePickerState();
}

class _InlineImagePickerState extends ConsumerState<InlineImagePicker> {
  int _cacheBuster = DateTime.now().millisecondsSinceEpoch;
  bool _isUploading = false;

  String? get _thumbnailUrl {
    final appPath = widget.currentAppPath;
    if (appPath == null || appPath.isEmpty) return null;
    final apiPath = AssetPathUtils.appPathToApiPath(appPath);
    return AssetServerConfig.fileUrl(apiPath, cacheBuster: _cacheBuster);
  }

  @override
  Widget build(BuildContext context) {
    final isConnected = ref.watch(isServerConnectedProvider);

    // When disconnected: show path as text only
    if (!isConnected) {
      return _buildDisconnectedView();
    }

    // When connected: show thumbnail or placeholder, clickable
    return InkWell(
      onTap: _isUploading ? null : _pickAndUpload,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 80,
        height: 80,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          color: Theme.of(context).colorScheme.surfaceContainerLow,
        ),
        child: _isUploading
            ? const Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : _buildContent(),
      ),
    );
  }

  Widget _buildDisconnectedView() {
    final path = widget.currentAppPath;
    // Seçicinin neden ölü olduğu hiçbir yerde yazmıyordu.
    const offlineReason = 'Asset server is offline — image upload unavailable.';
    if (path == null || path.isEmpty) {
      return const SizedBox(
        width: 80,
        height: 80,
        child: Tooltip(
          message: offlineReason,
          child: Center(
            child: Icon(Icons.cloud_off, size: 24, color: Colors.grey),
          ),
        ),
      );
    }
    return SizedBox(
      width: 80,
      height: 80,
      child: Tooltip(
        message: '$path\n$offlineReason',
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(4.0),
            child: Text(
              path.split('/').last,
              style: Theme.of(context).textTheme.labelSmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent() {
    final url = _thumbnailUrl;
    if (url == null) {
      // No path set — show placeholder
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.add_photo_alternate_outlined,
              size: 28,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 2),
            Text(
              'Pick',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      );
    }

    // Show thumbnail from server
    return ClipRRect(
      borderRadius: BorderRadius.circular(7),
      child: Image.network(
        url,
        fit: BoxFit.cover,
        width: 80,
        height: 80,
        errorBuilder: (context, error, stackTrace) => Center(
          child: Icon(
            Icons.broken_image_outlined,
            size: 28,
            color: Theme.of(context).colorScheme.error,
          ),
        ),
      ),
    );
  }

  Future<void> _pickAndUpload() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: widget.allowedExtensions,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;

    final file = result.files.first;
    if (file.bytes == null || file.name.isEmpty) return;

    // Validate extension client-side
    final ext = file.name.contains('.')
        ? file.name.split('.').last.toLowerCase()
        : '';
    if (!widget.allowedExtensions
        .map((e) => e.toLowerCase())
        .contains(ext)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Invalid file type: .$ext. '
            'Allowed: ${widget.allowedExtensions.join(", ")}',
          ),
        ),
      );
      return;
    }

    if (!mounted) return;
    setState(() => _isUploading = true);
    // Captured before the async gap: the picker may be gone afterwards.
    final container = ProviderScope.containerOf(context, listen: false);

    try {
      final client = ref.read(assetServerClientProvider);
      String apiPath;

      if (widget.currentAppPath != null &&
          widget.currentAppPath!.isNotEmpty) {
        // Overwrite at the same path
        apiPath = AssetPathUtils.appPathToApiPath(widget.currentAppPath!);
        await client.putFile(apiPath, file.bytes!);
      } else {
        var directory = widget.defaultDirectory;
        var targetFileName = widget.targetFileName;
        final resolve = widget.resolveUploadTarget;
        if (resolve != null) {
          final target = await resolve();
          if (target == null) {
            if (mounted) setState(() => _isUploading = false);
            return;
          }
          directory = target.directory;
          targetFileName = target.fileName;
        }
        // New file: use targetFileName if set, otherwise sanitize original name
        final String fileName;
        if (targetFileName != null) {
          // Enforce naming standard: use target name + .webp extension
          fileName = '$targetFileName.webp';
        } else {
          fileName = AssetPathUtils.sanitizeFilename(file.name);
        }
        final dir = directory.endsWith('/') ? directory : '$directory/';
        apiPath = '$dir$fileName';

        try {
          await client.createFile(apiPath, file.bytes!);
        } on AssetServerException catch (e) {
          if (e.statusCode == 409) {
            // File already exists — overwrite silently for standard names
            if (targetFileName != null) {
              // A standard name follows the id or book choice of the form, so
              // it can be another record's image (a moved reward keeps its old
              // file). The record being edited has no image yet on this path.
              if (AssetReferenceDetector.isReferenced(
                  container.read(contentStateProvider), apiPath)) {
                apiPath = await _createSuffixed(client, apiPath, file.bytes!);
              } else {
                await client.putFile(apiPath, file.bytes!);
              }
            } else {
              // Prompt user for non-standard names
              if (!mounted) return;
              final action = await _showConflictDialog(fileName);
              if (action == _ConflictAction.overwrite) {
                await client.putFile(apiPath, file.bytes!);
              } else if (action == _ConflictAction.rename) {
                apiPath = await _createSuffixed(client, apiPath, file.bytes!);
              } else {
                setState(() => _isUploading = false);
                return;
              }
            }
          } else {
            rethrow;
          }
        }
      }

      // The missing-asset check reads folder listings through this cache;
      // without this a just-uploaded file stays "not found" until an asset
      // tab happens to refresh the folder.
      final slash = apiPath.lastIndexOf('/');
      if (slash > 0) {
        container.invalidate(assetListProvider(apiPath.substring(0, slash)));
      }

      // Success — update cache buster and notify parent
      final newAppPath = AssetPathUtils.apiPathToAppPath(apiPath);
      if (!mounted) return;
      setState(() {
        _cacheBuster = DateTime.now().millisecondsSinceEpoch;
        _isUploading = false;
      });
      widget.onPathChanged(newAppPath);
    } on AssetServerException catch (e) {
      if (mounted) setState(() => _isUploading = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Upload error: ${e.message}')),
      );
    } catch (e) {
      if (mounted) setState(() => _isUploading = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Upload failed: $e')),
      );
    }
  }

  /// Creates the file next to the taken [apiPath], with a timestamp suffix,
  /// and returns the new path.
  Future<String> _createSuffixed(
    AssetServerClient client,
    String apiPath,
    Uint8List bytes,
  ) async {
    final dot = apiPath.lastIndexOf('.');
    final cut = dot > apiPath.lastIndexOf('/') ? dot : apiPath.length;
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final newPath =
        '${apiPath.substring(0, cut)}_$timestamp${apiPath.substring(cut)}';
    await client.createFile(newPath, bytes);
    return newPath;
  }

  Future<_ConflictAction?> _showConflictDialog(String filename) {
    return showDialog<_ConflictAction>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('File Already Exists'),
        content: Text(
          'A file named "$filename" already exists in this directory. '
          'What would you like to do?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(_ConflictAction.rename),
            child: const Text('Rename'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(_ConflictAction.overwrite),
            child: const Text('Overwrite'),
          ),
        ],
      ),
    );
  }
}

enum _ConflictAction { overwrite, rename }
