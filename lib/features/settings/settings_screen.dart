import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/lock_timeouts.dart';
import '../../core/errors/error_messages.dart';
import '../../data/providers.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../auth/auth_providers.dart';
import '../auth/owner_approval.dart';
import '../auth/recovery_code_panel.dart';
import '../auth/session.dart';
import 'backup_section.dart';
import 'pin_change_dialog.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  void _snack(BuildContext context, String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  /// Owner PIN, then a new code that is shown once. Used both for the first
  /// code on an upgraded shop and for replacing the current one.
  Future<void> _generateRecoveryCode(BuildContext context, WidgetRef ref, {required bool replacing}) async {
    final approval = await OwnerPinDialog.show(context, OwnerAction.regenerateRecoveryCode);
    if (approval == null || !context.mounted) return;
    try {
      final code = await ref.read(authRepositoryProvider).regenerateRecoveryCode(approval: approval);
      if (!context.mounted) return;
      await RecoveryCodeDialog.show(
        context,
        code,
        note: replacing ? AppStrings.recoveryCodeReplacedNote : null,
      );
    } catch (e) {
      if (context.mounted) _snack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final user = session.user;
    final shopName = ref.watch(shopNameProvider).value ?? '';
    final timeout = ref.watch(lockTimeoutProvider).value ?? LockTimeout.defaultValue;
    final biometricOn = ref.watch(biometricEnabledProvider).value ?? false;
    final biometricAvailable = ref.watch(biometricAvailableProvider).value ?? false;
    final isOwner = session.isOwner;
    final hasRecoveryCode = ref.watch(hasRecoveryCodeProvider).value ?? true;

    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.settingsTitle)),
      body: ListView(
        children: [
          if (isOwner && !hasRecoveryCode)
            _RecoveryPrompt(
              onGenerate: () => _generateRecoveryCode(context, ref, replacing: false),
            ),
          _Section(AppStrings.shopProfile),
          ListTile(
            leading: const Icon(Icons.store),
            title: Text(shopName),
            subtitle: user == null ? null : Text(user.role.label),
          ),
          _Section(AppStrings.securityAndPins),
          if (isOwner) ...[
            ListTile(
              leading: const Icon(Icons.timer),
              title: const Text(AppStrings.lockTimeoutLabel),
              trailing: DropdownButton<LockTimeout>(
                key: const ValueKey('lock-timeout'),
                value: timeout,
                underline: const SizedBox.shrink(),
                items: [
                  for (final t in LockTimeout.values)
                    DropdownMenuItem(value: t, child: Text(t.label)),
                ],
                onChanged: (value) {
                  if (value != null) {
                    ref.read(settingsRepositoryProvider).setLockTimeout(value);
                  }
                },
              ),
            ),
            SwitchListTile(
              key: const ValueKey('biometric-switch'),
              secondary: const Icon(Icons.fingerprint),
              title: const Text(AppStrings.biometricLabel),
              subtitle: biometricAvailable ? null : const Text(AppStrings.biometricUnavailable),
              value: biometricOn,
              onChanged: biometricAvailable || biometricOn
                  ? (enabled) async {
                      final repo = ref.read(settingsRepositoryProvider);
                      if (enabled) {
                        // Confirm biometrics work before relying on them.
                        final ok = await ref.read(biometricGatewayProvider).authenticate();
                        if (!ok) return;
                      }
                      await repo.setBiometricEnabled(enabled);
                    }
                  : null,
            ),
          ],
          ListTile(
            key: const ValueKey('change-own-pin'),
            leading: const Icon(Icons.password),
            title: Text(isOwner ? AppStrings.changeOwnerPin : AppStrings.changeStaffPin),
            onTap: user == null
                ? null
                : () async {
                    final done = await PinChangeDialog.show(
                      context,
                      title: isOwner ? AppStrings.changeOwnerPin : AppStrings.changeStaffPin,
                      askCurrent: true,
                      onSubmit: (current, next) => ref
                          .read(authRepositoryProvider)
                          .changeOwnPin(user.role, current, next),
                    );
                    if (done && context.mounted) _snack(context, AppStrings.pinChanged);
                  },
          ),
          if (isOwner)
            ListTile(
              key: const ValueKey('reset-staff-pin'),
              leading: const Icon(Icons.lock_reset),
              title: const Text(AppStrings.resetStaffPin),
              onTap: () async {
                final approval = await OwnerPinDialog.show(
                  context,
                  OwnerAction.resetStaffPin,
                );
                if (approval == null || !context.mounted) return;
                final done = await PinChangeDialog.show(
                  context,
                  title: AppStrings.resetStaffPin,
                  askCurrent: false,
                  onSubmit: (_, next) => ref
                      .read(authRepositoryProvider)
                      .resetStaffPin(next, approval: approval),
                );
                if (done && context.mounted) _snack(context, AppStrings.staffPinReset);
              },
            ),
          if (isOwner && hasRecoveryCode)
            ListTile(
              key: const ValueKey('regenerate-recovery'),
              leading: const Icon(Icons.vpn_key),
              title: const Text(AppStrings.regenerateRecoveryCode),
              onTap: () => _generateRecoveryCode(context, ref, replacing: true),
            ),
          // Backups hold PIN hashes, so only the Owner sees them (A5).
          if (isOwner) const BackupSection(),
          _Section(AppStrings.accountSection),
          ListTile(
            leading: const Icon(Icons.logout),
            title: const Text(AppStrings.signOut),
            onTap: () => ref.read(sessionProvider.notifier).signOut(),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Shown to the Owner when the shop has no Recovery Code yet (a shop upgraded
/// from an older version).
class _RecoveryPrompt extends StatelessWidget {
  const _RecoveryPrompt({required this.onGenerate});

  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: const ValueKey('recovery-prompt'),
      margin: const EdgeInsets.all(16),
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppStrings.recoveryPromptTitle,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: scheme.onTertiaryContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              AppStrings.recoveryPromptBody,
              style: TextStyle(color: scheme.onTertiaryContainer),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('generate-recovery'),
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: onGenerate,
              icon: const Icon(Icons.vpn_key),
              label: const Text(AppStrings.generateRecoveryCode),
            ),
          ],
        ),
      ),
    );
  }
}
