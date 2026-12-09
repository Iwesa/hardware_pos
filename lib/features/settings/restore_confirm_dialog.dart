import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';

/// Confirms a restore and asks whether to keep this phone's PINs.
///
/// Resolves to null when cancelled, otherwise to the "keep this phone's
/// current Owner and Staff PINs" choice (on by default).
class RestoreConfirmDialog extends StatefulWidget {
  const RestoreConfirmDialog({super.key, required this.message});

  final String message;

  static Future<bool?> show(BuildContext context, {required String message}) {
    return showDialog<bool>(
      context: context,
      builder: (_) => RestoreConfirmDialog(message: message),
    );
  }

  @override
  State<RestoreConfirmDialog> createState() => _RestoreConfirmDialogState();
}

class _RestoreConfirmDialogState extends State<RestoreConfirmDialog> {
  bool _keepPins = true;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text(AppStrings.restoreConfirmTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.message),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const ValueKey('restore-keep-pins'),
              contentPadding: EdgeInsets.zero,
              title: const Text(AppStrings.restoreKeepPins),
              subtitle: const Text(AppStrings.restoreKeepPinsHelp),
              value: _keepPins,
              onChanged: (value) => setState(() => _keepPins = value),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(AppStrings.cancel),
        ),
        FilledButton(
          key: const ValueKey('restore-replace'),
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(_keepPins),
          child: const Text(AppStrings.restoreReplace),
        ),
      ],
    );
  }
}
