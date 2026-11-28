import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/lock_timeouts.dart';
import '../../data/providers.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../auth/auth_providers.dart';
import '../auth/owner_approval.dart';
import '../auth/session.dart';
import 'backup_section.dart';
import 'pin_change_dialog.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  void _snack(BuildContext context, String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final user = session.user;
    final shopName = ref.watch(shopNameProvider).value ?? '';
    final timeout = ref.watch(lockTimeoutProvider).value ?? LockTimeout.defaultValue;
    final biometricOn = ref.watch(biometricEnabledProvider).value ?? false;
    final biometricAvailable = ref.watch(biometricAvailableProvider).value ?? false;
    final isOwner = session.isOwner;

    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.settingsTitle)),
      body: ListView(
        children: [
          _Section(AppStrings.shopProfile),
          ListTile(
            leading: const Icon(Icons.store),
            title: Text(shopName),
            subtitle: user == null ? null : Text(user.role.label),
          ),
          _Section(AppStrings.securitySection),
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
            leading: const Icon(Icons.password),
            title: const Text(AppStrings.changeMyPin),
            onTap: user == null
                ? null
                : () async {
                    final done = await PinChangeDialog.show(
                      context,
                      title: AppStrings.changeMyPin,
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
