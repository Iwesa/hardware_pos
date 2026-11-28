import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/kes.dart';
import '../../data/providers.dart';
import '../../shared/widgets/kes_widgets.dart';
import '../../shared/widgets/mpesa_code_field.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../auth/owner_approval.dart';
import '../auth/session.dart';
import '../customers/customer_picker.dart';
import 'cart.dart';
import 'tender_math.dart';

class _MpesaRow {
  _MpesaRow() : amount = TextEditingController(), code = TextEditingController();

  final TextEditingController amount;
  final TextEditingController code;
  bool override = false;

  void dispose() {
    amount.dispose();
    code.dispose();
  }
}

/// Tenders, customer and confirmation (R8). Cash above what is due is shown
/// as change and only the applied amount is sent to the repository.
class CheckoutScreen extends ConsumerStatefulWidget {
  const CheckoutScreen({super.key});

  @override
  ConsumerState<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends ConsumerState<CheckoutScreen> {
  final _formKey = GlobalKey<FormState>();
  final _cash = TextEditingController();
  final List<_MpesaRow> _mpesa = [];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _cash.dispose();
    for (final row in _mpesa) {
      row.dispose();
    }
    super.dispose();
  }

  static int _amount(TextEditingController c) => parseKes(c.text) ?? 0;

  List<MpesaEntry> get _mpesaEntries => [
    for (final row in _mpesa)
      MpesaEntry(amount: _amount(row.amount), code: row.code.text, override: row.override),
  ];

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    final notifier = ref.read(cartProvider.notifier);

    // Overrides approved earlier may have expired (60 s): ask again if so.
    if (ref.read(cartProvider).hasPriceOverride && !notifier.hasUsableApproval()) {
      final approval = await OwnerPinDialog.show(context, OwnerAction.priceOverride);
      if (approval == null || !mounted) return;
      notifier.setPriceApproval(approval);
    }

    final cart = ref.read(cartProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final tenders = buildTenders(
        total: cart.total,
        cashTendered: _amount(_cash),
        mpesa: _mpesaEntries,
      );
      final sale = await ref
          .read(salesRepositoryProvider)
          .checkout(cart.toRequest(tenders: tenders, recordedBy: user.id));
      notifier.clear();
      if (mounted) context.go('/sales/${sale.id}');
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
    final cart = ref.watch(cartProvider);
    final theme = Theme.of(context);

    TenderSummary? summary;
    String? tenderError;
    try {
      summary = summarizeTenders(
        total: cart.total,
        cashTendered: _amount(_cash),
        mpesaAmounts: [for (final m in _mpesaEntries) m.amount],
      );
    } on OverpaymentException {
      tenderError = AppStrings.mpesaExceedsTotal(formatKes(cart.total));
    }
    final needsCustomer = summary != null && summary.balance > 0 && cart.customer == null;
    final canSubmit = !_busy && !cart.isEmpty && summary != null && !needsCustomer;

    Widget summaryRow(String label, int amount, {Key? key, bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: strong ? theme.textTheme.titleLarge : theme.textTheme.titleMedium),
          Text(
            formatKes(amount),
            key: key,
            style: (strong ? theme.textTheme.titleLarge : theme.textTheme.titleMedium)
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.checkoutTitle)),
      body: SafeArea(
        child: Form(
          key: _formKey,
          onChanged: () => setState(() {}),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              summaryRow(AppStrings.totalLabel, cart.total, key: const ValueKey('checkout-total'), strong: true),
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  key: const ValueKey('checkout-customer'),
                  leading: const Icon(Icons.person),
                  title: Text(cart.customer?.name ?? AppStrings.noCustomer),
                  subtitle: Text(cart.customer?.phone ?? AppStrings.customerLabel),
                  trailing: cart.customer == null
                      ? const Icon(Icons.chevron_right)
                      : IconButton(
                          tooltip: AppStrings.removeCustomer,
                          icon: const Icon(Icons.close),
                          onPressed: () => ref.read(cartProvider.notifier).setCustomer(null),
                        ),
                  onTap: () async {
                    final picked = await CustomerPicker.show(context);
                    if (picked != null) ref.read(cartProvider.notifier).setCustomer(picked);
                  },
                ),
              ),
              const SizedBox(height: 12),
              KesField(
                key: const ValueKey('cash-tendered'),
                controller: _cash,
                label: AppStrings.cashTenderedLabel,
                allowEmpty: true,
              ),
              for (var i = 0; i < _mpesa.length; i++)
                _MpesaCard(
                  key: ValueKey('mpesa-row-$i'),
                  index: i,
                  row: _mpesa[i],
                  onOverrideChanged: (v) => setState(() => _mpesa[i].override = v),
                  onRemove: () => setState(() => _mpesa.removeAt(i).dispose()),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton.icon(
                  key: const ValueKey('add-mpesa'),
                  onPressed: () => setState(() => _mpesa.add(_MpesaRow())),
                  icon: const Icon(Icons.phone_android),
                  label: const Text(AppStrings.addMpesa),
                ),
              ),
              const Divider(height: 32),
              if (summary != null) ...[
                summaryRow(AppStrings.paidLabel, summary.paid, key: const ValueKey('checkout-paid')),
                if (summary.changeDue > 0)
                  summaryRow(AppStrings.changeDueLabel, summary.changeDue, key: const ValueKey('change-due'), strong: true),
                summaryRow(AppStrings.balanceLabel, summary.balance, key: const ValueKey('checkout-balance')),
              ],
              for (final message in [
                ?tenderError,
                if (needsCustomer) AppStrings.creditNeedsCustomer,
                ?_error,
              ])
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    message,
                    style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                key: const ValueKey('complete-sale'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: canSubmit ? _submit : null,
                child: _busy
                    ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text(AppStrings.completeSale),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MpesaCard extends StatelessWidget {
  const _MpesaCard({
    super.key,
    required this.index,
    required this.row,
    required this.onOverrideChanged,
    required this.onRemove,
  });

  final int index;
  final _MpesaRow row;
  final ValueChanged<bool> onOverrideChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
        child: Column(
          children: [
            Row(
              children: [
                const Expanded(child: Text(AppStrings.methodMpesa)),
                IconButton(
                  tooltip: AppStrings.removeMpesa,
                  icon: const Icon(Icons.close),
                  onPressed: onRemove,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(
                children: [
                  KesField(
                    key: ValueKey('mpesa-amount-$index'),
                    controller: row.amount,
                    label: AppStrings.mpesaAmountLabel,
                    allowZero: false,
                  ),
                  const SizedBox(height: 8),
                  MpesaCodeField(
                    key: ValueKey('mpesa-code-$index'),
                    controller: row.code,
                    manualOverride: row.override,
                  ),
                ],
              ),
            ),
            SwitchListTile(
              key: ValueKey('mpesa-override-$index'),
              contentPadding: const EdgeInsets.only(right: 8),
              title: const Text(AppStrings.mpesaOverrideLabel),
              value: row.override,
              onChanged: onOverrideChanged,
            ),
          ],
        ),
      ),
    );
  }
}
