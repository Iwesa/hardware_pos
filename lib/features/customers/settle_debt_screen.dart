import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/kes.dart';
import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import '../../data/repositories/customer_models.dart';
import '../../data/repositories/sales_models.dart';
import '../../shared/widgets/kes_widgets.dart';
import '../../shared/widgets/mpesa_code_field.dart';
import '../auth/session.dart';
import 'customer_providers.dart';

/// Lump-sum debt payment with a live oldest-first preview (R14).
class SettleDebtScreen extends ConsumerStatefulWidget {
  const SettleDebtScreen({super.key, required this.customerId});

  final int customerId;

  @override
  ConsumerState<SettleDebtScreen> createState() => _SettleDebtScreenState();
}

class _SettleDebtScreenState extends ConsumerState<SettleDebtScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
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

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    final amount = KesField.parse(_amount.text, allowZero: false)!;
    final tender = _method == PaymentMethod.cash
        ? Tender.cash(amount)
        : Tender.mpesa(amount, _code.text, mpesaOverride: _override);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(customerRepositoryProvider)
          .settleDebt(widget.customerId, tender, recordedBy: user.id);
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (_) => _AllocationSummary(result: result));
      if (mounted) context.pop();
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
    final customer = ref.watch(customerProvider(widget.customerId)).value;
    final open = ref.watch(openSalesProvider(widget.customerId)).value ?? const [];
    final outstanding = open.fold<int>(0, (sum, s) => sum + s.balance);
    final amount = KesField.parse(_amount.text) ?? 0;
    final over = amount > outstanding;
    final preview = over ? const <({Sale sale, int amount})>[] : allocateFifo(open, amount);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(customer?.name ?? AppStrings.settleTitle)),
      body: Form(
        key: _formKey,
        onChanged: () => setState(() {}),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(AppStrings.settleIntro, style: theme.textTheme.bodyLarge),
            const SizedBox(height: 8),
            Text(
              '${AppStrings.outstandingLabel}: ${formatKes(outstanding)}',
              key: const ValueKey('settle-outstanding'),
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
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
              key: const ValueKey('settle-amount'),
              controller: _amount,
              label: AppStrings.amountLabel,
              allowZero: false,
            ),
            if (_method == PaymentMethod.mpesa) ...[
              const SizedBox(height: 12),
              MpesaCodeField(
                key: const ValueKey('settle-code'),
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
            if (over)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  AppStrings.amountOver(formatKes(outstanding)),
                  key: const ValueKey('settle-over'),
                  style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600),
                ),
              ),
            if (preview.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(AppStrings.allocationPreview, style: theme.textTheme.titleMedium),
              for (final item in preview)
                ListTile(
                  key: ValueKey('preview-${item.sale.id}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.sale.saleNumber),
                  trailing: Text(formatKes(item.amount)),
                ),
              Text(AppStrings.remainingOwed(formatKes(outstanding - amount))),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('settle-submit'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: _busy || over || amount <= 0 ? null : _submit,
              child: const Text(AppStrings.recordPayment),
            ),
          ],
        ),
      ),
    );
  }
}

class _AllocationSummary extends StatelessWidget {
  const _AllocationSummary({required this.result});

  final SettlementResult result;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(AppStrings.allocationDone),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final a in result.allocations)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                AppStrings.allocationLine(
                  a.saleNumber,
                  formatKes(a.amount),
                  AppStrings.saleStatusLabel(a.newStatus),
                ),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            AppStrings.remainingOwed(formatKes(result.remainingOutstanding)),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
      actions: [
        FilledButton(
          key: const ValueKey('allocation-ok'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(AppStrings.ok),
        ),
      ],
    );
  }
}
