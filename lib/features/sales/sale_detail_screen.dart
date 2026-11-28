import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/kes.dart';
import '../../data/providers.dart';
import '../../data/repositories/sales_models.dart';
import '../../data/services/receipt_builder.dart';
import '../../shared/widgets/kes_widgets.dart';
import '../../shared/widgets/mpesa_code_field.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../../shared/widgets/status_badge.dart';
import '../auth/owner_approval.dart';
import '../auth/session.dart';
import '../pos/pos_providers.dart';

/// Receipt preview, sharing, later payment and cancellation (R8.11, R8.12,
/// R15, R18).
class SaleDetailScreen extends ConsumerWidget {
  const SaleDetailScreen({super.key, required this.saleId});

  final int saleId;

  void _snack(BuildContext context, String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _share(BuildContext context, WidgetRef ref, SaleReceiptData data, {required bool pdf}) async {
    final share = ref.read(shareServiceProvider);
    try {
      if (pdf) {
        await share.shareFile(
          await ReceiptBuilder.buildPdf(data),
          ReceiptBuilder.pdfFileName(data.sale),
          mimeType: 'application/pdf',
        );
      } else {
        await share.shareText(
          ReceiptBuilder.buildText(data),
          subject: AppStrings.receiptNumber(data.sale.saleNumber),
        );
      }
    } catch (e) {
      if (context.mounted) _snack(context, describeError(e));
    }
  }

  Future<void> _recordPayment(BuildContext context, WidgetRef ref, SaleReceiptData data) async {
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _PaymentDialog(
        balance: data.sale.balance,
        onSubmit: (tender) => ref
            .read(salesRepositoryProvider)
            .recordSalePayment(data.sale.id, tender, recordedBy: user.id),
      ),
    );
    if (done == true && context.mounted) _snack(context, AppStrings.paymentRecorded);
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref, SaleReceiptData data) async {
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    final reason = await showDialog<String>(context: context, builder: (_) => const _ReasonDialog());
    if (reason == null || !context.mounted) return;
    final approval = await OwnerPinDialog.show(context, OwnerAction.cancelSale);
    if (approval == null || !context.mounted) return;
    try {
      await ref
          .read(salesRepositoryProvider)
          .cancelSale(data.sale.id, reason: reason, approval: approval, recordedBy: user.id);
      if (context.mounted) _snack(context, AppStrings.saleCancelled);
    } catch (e) {
      if (context.mounted) _snack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final receipt = ref.watch(receiptProvider(saleId));
    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.receiptTitle)),
      body: receipt.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(describeError(e))),
        data: (data) {
          final sale = data.sale;
          final open = sale.status == SaleStatus.credit || sale.status == SaleStatus.partial;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(sale.saleNumber, style: Theme.of(context).textTheme.titleLarge),
                  ),
                  StatusBadge.sale(context, sale.status),
                ],
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(
                    ReceiptBuilder.buildText(data),
                    key: const ValueKey('receipt-text'),
                    style: const TextStyle(fontFamily: 'monospace', height: 1.4),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey('share-text'),
                      onPressed: () => _share(context, ref, data, pdf: false),
                      icon: const Icon(Icons.share),
                      label: const Text(AppStrings.shareText),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('share-pdf'),
                      onPressed: () => _share(context, ref, data, pdf: true),
                      icon: const Icon(Icons.picture_as_pdf),
                      label: const Text(AppStrings.sharePdf),
                    ),
                  ),
                ],
              ),
              if (open) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('record-payment'),
                  onPressed: () => _recordPayment(context, ref, data),
                  icon: const Icon(Icons.payments),
                  label: Text('${AppStrings.payBalance} (${formatKes(sale.balance)})'),
                ),
              ],
              if (sale.status != SaleStatus.cancelled) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('cancel-sale'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: () => _cancel(context, ref, data),
                  icon: const Icon(Icons.block),
                  label: const Text(AppStrings.cancelSale),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog();

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(AppStrings.cancelSale),
      content: Form(
        key: _formKey,
        child: TextFormField(
          key: const ValueKey('cancel-reason'),
          controller: _reason,
          maxLength: Validation.reasonMaxLength,
          decoration: const InputDecoration(labelText: AppStrings.cancelSaleReason),
          validator: (v) => (v ?? '').trim().isEmpty ? AppStrings.reasonRule : null,
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text(AppStrings.cancel)),
        FilledButton(
          key: const ValueKey('cancel-reason-ok'),
          onPressed: () {
            if (_formKey.currentState!.validate()) Navigator.of(context).pop(_reason.text.trim());
          },
          child: const Text(AppStrings.confirm),
        ),
      ],
    );
  }
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.balance, required this.onSubmit});

  final int balance;
  final Future<void> Function(Tender tender) onSubmit;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: '${widget.balance}');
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
    final amount = KesField.parse(_amount.text, allowZero: false)!;
    final tender = _method == PaymentMethod.cash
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
    return AlertDialog(
      title: const Text(AppStrings.payBalance),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<PaymentMethod>(
                segments: const [
                  ButtonSegment(value: PaymentMethod.cash, label: Text(AppStrings.methodCash)),
                  ButtonSegment(value: PaymentMethod.mpesa, label: Text(AppStrings.methodMpesa)),
                ],
                selected: {_method},
                onSelectionChanged: (s) => setState(() => _method = s.first),
              ),
              const SizedBox(height: 12),
              KesField(controller: _amount, label: AppStrings.amountLabel, allowZero: false),
              if (_method == PaymentMethod.mpesa) ...[
                const SizedBox(height: 12),
                MpesaCodeField(controller: _code, manualOverride: _override),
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
        FilledButton(onPressed: _busy ? null : _save, child: const Text(AppStrings.save)),
      ],
    );
  }
}
