import 'package:flutter/material.dart';

import '../../../data/services/asset_server_client.dart';

/// Asks before deleting [entry], and refuses when the app's own code uses it.
///
/// The asset server reports uses that content JSON cannot reveal. If the
/// lookup fails, [requireCodeCheck] blocks deletion instead of warning.
///
/// Returns whether the caller should go ahead with the delete.
Future<bool> confirmAssetDelete({
  required BuildContext context,
  required AssetServerClient client,
  required FileEntry entry,
  required String title,
  bool requireCodeCheck = false,
}) async {
  List<CodeReference>? references;
  try {
    references = await client.findCodeReferences(entry.path);
  } catch (_) {
    references = null;
  }
  if (!context.mounted) return false;

  final checkFailed = references == null;
  if (references?.isNotEmpty ?? requireCodeCheck) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cannot Delete'),
        scrollable: true,
        content: checkFailed
            ? Text(
                "Could not check whether the app's code uses "
                "${entry.name}. Try again before deleting it.",
              )
            : Column(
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
