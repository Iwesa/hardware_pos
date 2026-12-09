import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/recovery_code.dart';
import '../../data/providers.dart';
import 'recovery_code_panel.dart';

/// Forgotten Owner PIN: the Owner enters the saved Recovery Code and a new
/// PIN, then gets a fresh Recovery Code. Wrong codes count as failed PIN
/// attempts, so the same lockout applies.
class ForgotOwnerPinScreen extends ConsumerStatefulWidget {
  const ForgotOwnerPinScreen({super.key});

  @override
  ConsumerState<ForgotOwnerPinScreen> createState() => _ForgotOwnerPinScreenState();
}

class _ForgotOwnerPinScreenState extends ConsumerState<ForgotOwnerPinScreen> {
  final _formKey = GlobalKey<FormState>();
  final _code = TextEditingController();
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  /// Set once the PIN is changed; the fresh code is shown until confirmed.
  String? _freshCode;

  @override
  void dispose() {
    _code.dispose();
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final fresh = await ref
          .read(authRepositoryProvider)
          .resetOwnerPinWithRecoveryCode(_code.text, _pin.text);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _freshCode = fresh;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeError(e);
      });
    }
  }

  Widget _pinField(TextEditingController controller, String label, String? Function(String?) validator) {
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

  @override
  Widget build(BuildContext context) {
    final fresh = _freshCode;
    return Scaffold(
      appBar: AppBar(
        title: Text(fresh == null ? AppStrings.forgotOwnerPinTitle : AppStrings.recoveryCodeTitle),
        automaticallyImplyLeading: fresh == null,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: fresh != null
                  ? RecoveryCodePanel(
                      code: fresh,
                      note: '${AppStrings.ownerPinResetDone} ${AppStrings.recoveryCodeReplacedNote}',
                      confirmLabel: AppStrings.recoveryCodeDone,
                      onConfirmed: () => Navigator.of(context).pop(true),
                    )
                  : Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(AppStrings.forgotOwnerPinIntro),
                          const SizedBox(height: 16),
                          TextFormField(
                            key: const ValueKey('recovery-code-field'),
                            controller: _code,
                            decoration: const InputDecoration(labelText: AppStrings.recoveryCodeLabel),
                            textCapitalization: TextCapitalization.characters,
                            enableSuggestions: false,
                            autocorrect: false,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\- ]')),
                              LengthLimitingTextInputFormatter(20),
                            ],
                            validator: (v) => RecoveryCodeGenerator.isWellFormed(v ?? '')
                                ? null
                                : AppStrings.recoveryCodeRule,
                          ),
                          _pinField(
                            _pin,
                            AppStrings.newPinLabel,
                            (v) => Validation.pin.hasMatch(v ?? '') ? null : AppStrings.pinRule,
                          ),
                          _pinField(
                            _confirm,
                            AppStrings.confirmNewPinLabel,
                            (v) => v == _pin.text ? null : AppStrings.pinMismatch,
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                _error!,
                                key: const ValueKey('forgot-error'),
                                style: TextStyle(color: Theme.of(context).colorScheme.error),
                              ),
                            ),
                          ],
                          const SizedBox(height: 20),
                          FilledButton(
                            key: const ValueKey('forgot-submit'),
                            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                            onPressed: _busy ? null : _submit,
                            child: const Text(AppStrings.resetOwnerPinAction),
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
