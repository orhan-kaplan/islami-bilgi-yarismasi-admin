import 'package:flutter/material.dart';

import '../../../data/services/asset_server_client.dart';

/// Asks before deleting [entry], and refuses when the app's own code uses it.
///
/// Icons, sounds and some images are referenced only from the app's code,
/// never from content JSON, so a content reference check cannot see them;
/// deleting one shows a broken image or silences a sound in the app. The
/// asset server reports those uses ([AssetServerClient.findCodeReferences]).
/// When that check fails, the confirmation says so instead of pretending the
/// file is unused.
///
/// Returns whether the caller should go ahead with the delete.
Future<bool> confirmAssetDelete({
  required BuildContext context,
  required AssetServerClient client,
  required FileEntry entry,
  required String title,
}) async {
  List<CodeReference>? references;
  try {
    references = await client.findCodeReferences(entry.path);
  } catch (_) {
    references = null;
  }
  if (!context.mounted) return false;

  if (references != null && references.isNotEmpty) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cannot Delete'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("${entry.name} is used by the app's code:"),
            const SizedBox(height: 8),
            ...references!.map(
              (r) => Padding(
                padding: const EdgeInsets.only(left: 8, bottom: 4),
                child: Text('• $r'),
              ),
            ),
            const SizedBox(height: 8),
            const Text('Use Replace to change the file instead.'),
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
    return false;
  }

  final checkFailed = references == null;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Are you sure you want to delete ${entry.name}?'),
          if (checkFailed) ...[
            const SizedBox(height: 8),
            Text(
              "Could not check whether the app's code uses this file.",
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return confirmed == true;
}
