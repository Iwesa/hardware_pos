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

  Future<void> _backup() => _run(() async {
    await ref.read(backupServiceProvider).exportAndShare();
    _snack(AppStrings.backupDone);
  });

  Future<void> _restore() async {
    // R20.1: Owner approval before the file picker opens.
    final approval = await OwnerPinDialog.show(context, OwnerAction.restoreBackup);
    if (approval == null || !mounted) return;
    await _run(() async {
      final service = ref.read(restoreServiceProvider);
      final session = service.begin(approval);
      final candidate = await service.prepare(session, ref.read(backupFilePickerProvider));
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

      await service.restore(session, candidate);
      // Everyone signs in again against the restored profiles (R20.8).
      ref.read(sessionProvider.notifier).signOut();
      ref.invalidate(setupCompleteProvider);
      _snack(AppStrings.restoreDone);
    });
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
        ListTile(
          key: const ValueKey('backup-export'),
          leading: const Icon(Icons.backup),
          title: const Text(AppStrings.backupExport),
          subtitle: Text(
            last == null ? AppStrings.backupNeverDone : AppStrings.backupLast(EatTime.formatDateTime(last)),
          ),
          enabled: !_busy,
          onTap: _backup,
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
