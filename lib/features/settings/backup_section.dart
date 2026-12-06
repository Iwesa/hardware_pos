import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/eat_clock.dart';
import '../../shared/widgets/confirmation_dialog.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../auth/auth_providers.dart';
import '../auth/owner_approval.dart';
import '../auth/session.dart';
import 'backup_providers.dart';

/// Owner-only backup and restore (R19, R20).
class BackupSection extends ConsumerStatefulWidget {
  const BackupSection({super.key});

  @override
  ConsumerState<BackupSection> createState() => _BackupSectionState();
}

class _BackupSectionState extends ConsumerState<BackupSection> {
  bool _busy = false;

  void _snack(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() body) async {
    setState(() => _busy = true);
    try {
      await body();
    } catch (e) {
      _snack(describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Backup buttons are at least 48 dp tall (R21.6).
  static const double _buttonHeight = 48;

  Future<void> _backup() => _run(() async {
    await ref.read(backupServiceProvider).exportAndShare();
    _snack(AppStrings.backupDone);
  });

  Future<void> _saveToDevice() => _run(() async {
    final saved = await ref.read(backupServiceProvider).saveBackupToDevice();
    // A cancelled "Save as" dialog is not an error: no message.
    if (saved != null) _snack(AppStrings.backupSaved);
  });

  Future<void> _restore() async {
    // R20.1: Owner approval before the file picker opens.
    final approval = await OwnerPinDialog.show(context, OwnerAction.restoreBackup);
    if (approval == null || !mounted) return;

    // This section unmounts when the router switches to the restoring screen
    // before the swap, so everything used after that point is captured now.
    // The provider container and the root messenger outlive this widget.
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final service = container.read(restoreServiceProvider);

    void show(String message, {Duration duration = const Duration(seconds: 4)}) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message), duration: duration));
    }

    setState(() => _busy = true);
    try {
      final session = service.begin(approval);
      final candidate = await service.prepare(session, container.read(backupFilePickerProvider));
      if (candidate == null || !mounted) return;

      final newest = candidate.newestSaleDate;
      final ok = await ConfirmationDialog.show(
        context,
        title: AppStrings.restoreConfirmTitle,
        message: AppStrings.restoreConfirmMessage(
          newest == null ? AppStrings.restoreNoSales : EatTime.formatDate(newest),
          candidate.productCount,
        ),
        confirmLabel: AppStrings.restoreReplace,
        destructive: true,
      );
      if (!ok) return;

      await service.restore(
        session,
        candidate,
        beforeSwap: () async {
          // The router now shows only the static restoring screen, and
          // everyone signs in again afterwards (R20.8). Every screen reading
          // the database unmounts; two frames let that finish.
          container.read(isRestoringDatabaseProvider.notifier).set(true);
          container.read(sessionProvider.notifier).signOut();
          await WidgetsBinding.instance.endOfFrame;
          await WidgetsBinding.instance.endOfFrame;
        },
      );
      container.invalidate(setupCompleteProvider);
      show(AppStrings.restoreDone);
    } catch (e) {
      show(describeError(e));
    } finally {
      // Leave the restoring screen (to the lock screen) and clear the
      // spinner, even after a timeout or a failure.
      container.read(isRestoringDatabaseProvider.notifier).set(false);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = ref.watch(lastBackupProvider).value;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            AppStrings.backupSection,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            last == null ? AppStrings.backupNeverDone : AppStrings.backupLast(EatTime.formatDateTime(last)),
            key: const ValueKey('backup-last'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const ValueKey('backup-export'),
                style: FilledButton.styleFrom(minimumSize: const Size(48, _buttonHeight)),
                onPressed: _busy ? null : _backup,
                icon: const Icon(Icons.share),
                label: const Text(AppStrings.backupExport),
              ),
              FilledButton.tonalIcon(
                key: const ValueKey('backup-save'),
                style: FilledButton.styleFrom(minimumSize: const Size(48, _buttonHeight)),
                onPressed: _busy ? null : _saveToDevice,
                icon: const Icon(Icons.save_alt),
                label: const Text(AppStrings.backupSaveToDevice),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text(AppStrings.backupSaveToDeviceHint, style: theme.textTheme.bodySmall),
        ),
        ListTile(
          key: const ValueKey('backup-restore'),
          leading: const Icon(Icons.settings_backup_restore),
          title: const Text(AppStrings.backupRestore),
          enabled: !_busy,
          onTap: _restore,
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
