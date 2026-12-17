import 'package:material_ui/material_ui.dart';

import 'package:yata/l10n/app_localizations.dart';

/// Shows a standard two-button confirmation dialog (`Cancel` / [confirmLabel])
/// and returns `true` only when the user taps the confirm action.
Future<bool> showConfirmDialog({
  required BuildContext context,
  required String title,
  required String content,
  required String confirmLabel,
  String? cancelLabel,
  bool destructive = false,
}) async {
  final resolvedCancel = cancelLabel ?? AppLocalizations.of(context).cancel;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final colorScheme = Theme.of(ctx).colorScheme;
      return AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(resolvedCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: colorScheme.error,
                    foregroundColor: colorScheme.onError,
                  )
                : null,
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}
