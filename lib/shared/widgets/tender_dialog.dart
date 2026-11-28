import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/errors/error_messages.dart';
import '../../data/repositories/sales_models.dart';
import 'kes_widgets.dart';
import 'mpesa_code_field.dart';

/// One payment: Cash or M-Pesa, amount and code. [onSubmit] receives the
/// tender, or null when [allowZero] is set and the amount is 0 (no payment).
/// Resolves to true when [onSubmit] succeeded.
class TenderDialog extends StatefulWidget {
  const TenderDialog({
    super.key,
    required this.title,
    required this.onSubmit,
    this.initialAmount,
    this.message,
    this.amountLabel = AppStrings.amountLabel,
    this.allowZero = false,
    this.submitLabel = AppStrings.save,
  });

  final String title;
  final String? message;
  final int? initialAmount;
  final String amountLabel;
  final bool allowZero;
  final String submitLabel;
  final Future<void> Function(Tender? tender) onSubmit;

  static Future<bool> show(
    BuildContext context, {
    required String title,
    required Future<void> Function(Tender? tender) onSubmit,
    int? initialAmount,
    String? message,
    String amountLabel = AppStrings.amountLabel,
    bool allowZero = false,
    String submitLabel = AppStrings.save,
  }) async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => TenderDialog(
        title: title,
        onSubmit: onSubmit,
        initialAmount: initialAmount,
        message: message,
        amountLabel: amountLabel,
        allowZero: allowZero,
        submitLabel: submitLabel,
      ),
    );
    return done ?? false;
  }

  @override
  State<TenderDialog> createState() => _TenderDialogState();
}

class _TenderDialogState extends State<TenderDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: widget.initialAmount?.toString() ?? '');
  final _code = TextEditingController();
  PaymentMethod _method = PaymentMethod.cash;
  bool _override = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final amount = KesField.parse(_amount.text, allowZero: widget.allowZero)!;
    final Tender? tender = amount == 0
        ? null
        : _method == PaymentMethod.cash
        ? Tender.cash(amount)
        : Tender.mpesa(amount, _code.text, mpesaOverride: _override);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(tender);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasAmount = (KesField.parse(_amount.text) ?? 0) > 0;
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          onChanged: () => setState(() {}),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.message != null)
                Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(widget.message!)),
              SegmentedButton<PaymentMethod>(
                segments: const [
                  ButtonSegment(value: PaymentMethod.cash, label: Text(AppStrings.methodCash)),
                  ButtonSegment(value: PaymentMethod.mpesa, label: Text(AppStrings.methodMpesa)),
                ],
                selected: {_method},
                onSelectionChanged: (s) => setState(() => _method = s.first),
              ),
              const SizedBox(height: 12),
              KesField(
                key: const ValueKey('tender-amount'),
                controller: _amount,
                label: widget.amountLabel,
                allowZero: widget.allowZero,
              ),
              if (_method == PaymentMethod.mpesa && hasAmount) ...[
                const SizedBox(height: 12),
                MpesaCodeField(
                  key: const ValueKey('tender-code'),
                  controller: _code,
                  manualOverride: _override,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(AppStrings.mpesaOverrideLabel),
                  value: _override,
                  onChanged: (v) => setState(() => _override = v),
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text(AppStrings.cancel),
        ),
        FilledButton(
          key: const ValueKey('tender-save'),
          onPressed: _busy ? null : _save,
          child: Text(widget.submitLabel),
        ),
      ],
    );
  }
}
