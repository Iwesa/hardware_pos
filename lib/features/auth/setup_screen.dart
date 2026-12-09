import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/roles.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/error_messages.dart';
import '../../data/providers.dart';
import 'auth_providers.dart';
import 'recovery_code_panel.dart';
import 'session.dart';

/// First-run setup (R1.1): shop details and the two PINs.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _shopName = TextEditingController();
  final _shopPhone = TextEditingController();
  final _ownerPin = TextEditingController();
  final _ownerPinConfirm = TextEditingController();
  final _staffPin = TextEditingController();
  final _staffPinConfirm = TextEditingController();
  bool _busy = false;
  String? _error;

  /// The Owner Recovery Code shown in the second step. It is only stored once
  /// the Owner confirms it was saved.
  String? _recoveryCode;

  @override
  void dispose() {
    for (final c in [
      _shopName,
      _shopPhone,
      _ownerPin,
      _ownerPinConfirm,
      _staffPin,
      _staffPinConfirm,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _review() {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _recoveryCode = ref.read(authRepositoryProvider).newRecoveryCode();
      _error = null;
    });
  }

  Future<void> _submit() async {
    final code = _recoveryCode;
    if (code == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).completeSetup(
        shopName: _shopName.text,
        shopPhone: _shopPhone.text,
        ownerPin: _ownerPin.text,
        staffPin: _staffPin.text,
        recoveryCode: code,
      );
      await ref.read(sessionProvider.notifier).signIn(Role.owner, _ownerPin.text);
      ref.invalidate(setupCompleteProvider);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeError(e);
      });
    }
  }

  String? _pinValidator(String? value) =>
      Validation.pin.hasMatch(value ?? '') ? null : AppStrings.pinRule;

  String? Function(String?) _confirmValidator(TextEditingController other) =>
      (value) => value == other.text ? null : AppStrings.pinMismatch;

  Widget _pinField(
    TextEditingController controller,
    String label,
    String? Function(String?) validator,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextFormField(
        controller: controller,
        decoration: InputDecoration(labelText: label, counterText: ''),
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        keyboardType: TextInputType.number,
        maxLength: 6,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        validator: validator,
      ),
    );
  }

  Widget _recoveryStep(BuildContext context, String code) {
    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.recoveryCodeTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RecoveryCodePanel(
                    code: code,
                    confirmLabel: AppStrings.finishSetup,
                    busy: _busy,
                    onConfirmed: _submit,
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ],
                  TextButton(
                    key: const ValueKey('recovery-back'),
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: _busy ? null : () => setState(() => _recoveryCode = null),
                    child: const Text(AppStrings.recoveryCodeBack),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final code = _recoveryCode;
    if (code != null) return _recoveryStep(context, code);
    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.setupTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(AppStrings.setupIntro),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _shopName,
                      decoration: const InputDecoration(labelText: AppStrings.shopNameLabel),
                      textCapitalization: TextCapitalization.words,
                      validator: (v) {
                        final name = (v ?? '').trim();
                        return name.isEmpty || name.length > Validation.productNameMaxLength
                            ? AppStrings.shopNameRule
                            : null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _shopPhone,
                      decoration: const InputDecoration(labelText: AppStrings.shopPhoneLabel),
                      keyboardType: TextInputType.phone,
                      validator: (v) =>
                          Validation.kenyanPhone.hasMatch((v ?? '').replaceAll(' ', ''))
                          ? null
                          : AppStrings.phoneRule,
                    ),
                    _pinField(_ownerPin, AppStrings.ownerPinLabel, _pinValidator),
                    _pinField(
                      _ownerPinConfirm,
                      AppStrings.confirmOwnerPinLabel,
                      _confirmValidator(_ownerPin),
                    ),
                    _pinField(_staffPin, AppStrings.staffPinLabel, _pinValidator),
                    _pinField(
                      _staffPinConfirm,
                      AppStrings.confirmStaffPinLabel,
                      _confirmValidator(_staffPin),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      key: const ValueKey('setup-continue'),
                      onPressed: _busy ? null : _review,
                      child: const Text(AppStrings.setupContinue),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
