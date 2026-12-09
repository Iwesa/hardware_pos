import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/roles.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/errors/error_messages.dart';
import '../../shared/widgets/pin_pad.dart';
import 'auth_providers.dart';
import 'forgot_owner_pin_screen.dart';
import 'session.dart';

/// Profile picker plus PIN entry (R1.4, R1.5), and the idle lock screen (R1.8).
class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  Role? _picked;
  bool _triedBiometric = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoBiometric());
  }

  Future<void> _autoBiometric() async {
    if (!mounted || _triedBiometric) return;
    final session = ref.read(sessionProvider);
    if (!session.isSignedIn || !session.locked) return;
    _triedBiometric = true;
    await ref.read(sessionProvider.notifier).unlockWithBiometric();
  }

  Future<String?> _submitPin(Role role, String pin) async {
    final notifier = ref.read(sessionProvider.notifier);
    final session = ref.read(sessionProvider);
    try {
      if (session.isSignedIn) {
        await notifier.unlockWithPin(pin);
      } else {
        await notifier.signIn(role, pin);
      }
      return null;
    } on UnauthorizedPinException catch (e) {
      return describeError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final role = session.user?.role ?? _picked;
    final biometricEnabled = ref.watch(biometricEnabledProvider).value ?? false;
    final biometricAvailable = ref.watch(biometricAvailableProvider).value ?? false;

    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.lockTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: role == null
                  ? _ProfilePicker(onPick: (r) => setState(() => _picked = r))
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          AppStrings.enterPinFor(role),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        PinPad(
                          key: ValueKey('pin-${role.name}'),
                          submitLabel: session.isSignedIn
                              ? AppStrings.unlock
                              : AppStrings.signIn,
                          onSubmit: (pin) => _submitPin(role, pin),
                        ),
                        if (role == Role.owner)
                          TextButton(
                            key: const ValueKey('forgot-owner-pin'),
                            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<bool>(builder: (_) => const ForgotOwnerPinScreen()),
                            ),
                            child: const Text(AppStrings.forgotOwnerPin),
                          ),
                        if (session.locked && biometricEnabled && biometricAvailable) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: () =>
                                ref.read(sessionProvider.notifier).unlockWithBiometric(),
                            icon: const Icon(Icons.fingerprint),
                            label: const Text(AppStrings.useBiometric),
                          ),
                        ],
                        TextButton(
                          onPressed: () {
                            ref.read(sessionProvider.notifier).signOut();
                            setState(() => _picked = null);
                          },
                          child: const Text(AppStrings.switchProfile),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfilePicker extends StatelessWidget {
  const _ProfilePicker({required this.onPick});

  final ValueChanged<Role> onPick;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          AppStrings.chooseProfile,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 24),
        for (final role in Role.values) ...[
          FilledButton.icon(
            key: ValueKey('profile-${role.name}'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64)),
            onPressed: () => onPick(role),
            icon: Icon(role == Role.owner ? Icons.admin_panel_settings : Icons.badge),
            label: Text(role.label),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}
