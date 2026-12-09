import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';

/// Shows a Recovery Code once and asks the Owner to confirm it was saved
/// before [onConfirmed] can run.
class RecoveryCodePanel extends StatefulWidget {
  const RecoveryCodePanel({
    super.key,
    required this.code,
    required this.confirmLabel,
    required this.onConfirmed,
    this.note,
    this.busy = false,
  });

  final String code;
  final String confirmLabel;
  final VoidCallback onConfirmed;

  /// Extra line above the code, for example that an earlier code stopped working.
  final String? note;

  /// Disables the confirm button while the caller is saving.
  final bool busy;

  @override
  State<RecoveryCodePanel> createState() => _RecoveryCodePanelState();
}

class _RecoveryCodePanelState extends State<RecoveryCodePanel> {
  bool _saved = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text(AppStrings.recoveryCodeCopied)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(AppStrings.recoveryCodeIntro),
        if (widget.note != null) ...[
          const SizedBox(height: 8),
          Text(widget.note!, key: const ValueKey('recovery-note')),
        ],
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Semantics(
            label: '${AppStrings.recoveryCodeTitle}: ${widget.code.split('').join(' ')}',
            child: ExcludeSemantics(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SelectableText(
                  widget.code,
                  key: const ValueKey('recovery-code'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('recovery-copy'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _copy,
          icon: const Icon(Icons.copy),
          label: const Text(AppStrings.recoveryCodeCopy),
        ),
        const SizedBox(height: 4),
        Text(AppStrings.recoveryCodeShownOnce, style: theme.textTheme.bodySmall),
        CheckboxListTile(
          key: const ValueKey('recovery-saved'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(AppStrings.recoveryCodeSavedCheck),
          value: _saved,
          onChanged: (value) => setState(() => _saved = value ?? false),
        ),
        const SizedBox(height: 8),
        FilledButton(
          key: const ValueKey('recovery-confirm'),
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _saved && !widget.busy ? widget.onConfirmed : null,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// A dialog that shows [code] once. Resolves when the Owner confirms.
abstract final class RecoveryCodeDialog {
  static Future<void> show(BuildContext context, String code, {String? note}) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text(AppStrings.recoveryCodeTitle),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: RecoveryCodePanel(
                code: code,
                note: note,
                confirmLabel: AppStrings.recoveryCodeDone,
                onConfirmed: () => Navigator.of(dialogContext).pop(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
