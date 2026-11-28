import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../../core/utils/stock_qty.dart';
import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import '../../data/repositories/reservation_models.dart';
import '../../data/repositories/sales_models.dart';
import '../../shared/widgets/kes_widgets.dart';
import '../../shared/widgets/mpesa_code_field.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../../shared/widgets/product_picker.dart';
import '../../shared/widgets/qty_keypad_dialog.dart';
import '../auth/owner_approval.dart';
import '../auth/session.dart';
import '../customers/customer_picker.dart';

class _HoldDraftLine {
  _HoldDraftLine(this.product, this.quantity) : price = product.sellingPrice;

  final Product product;
  StockQty quantity;
  int price;

  int get lineTotal => quantity.priceFor(price);
}

/// Create a hold: customer (required), items at locked prices, optional
/// collection date and optional deposit (R11).
class NewReservationScreen extends ConsumerStatefulWidget {
  const NewReservationScreen({super.key});

  @override
  ConsumerState<NewReservationScreen> createState() => _NewReservationScreenState();
}

class _NewReservationScreenState extends ConsumerState<NewReservationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _depositAmount = TextEditingController();
  final _depositCode = TextEditingController();
  final List<_HoldDraftLine> _lines = [];
  Customer? _customer;
  DateTime? _expected;
  PaymentMethod _depositMethod = PaymentMethod.cash;
  bool _override = false;
  OwnerApproval? _approval;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _depositAmount.dispose();
    _depositCode.dispose();
    super.dispose();
  }

  int get _total => _lines.fold<int>(0, (sum, l) => sum + l.lineTotal);
  bool get _hasOverride => _lines.any((l) => l.price != l.product.sellingPrice);

  Future<void> _addItem() async {
    final product = await ProductPicker.show(context);
    if (product == null || !mounted) return;
    final existing = _lines.where((l) => l.product.id == product.id).firstOrNull;
    final qty = await QtyKeypadDialog.show(
      context,
      unit: product.unit,
      initial: existing?.quantity ?? StockQty.one,
      title: product.name,
    );
    if (qty == null) return;
    setState(() {
      // One line per product.
      if (existing != null) {
        existing.quantity = qty;
      } else {
        _lines.add(_HoldDraftLine(product, qty));
      }
    });
  }

  Future<void> _editQty(_HoldDraftLine line) async {
    final qty = await QtyKeypadDialog.show(
      context,
      unit: line.product.unit,
      initial: line.quantity,
      title: line.product.name,
    );
    if (qty != null) setState(() => line.quantity = qty);
  }

  Future<void> _editPrice(_HoldDraftLine line) async {
    final controller = TextEditingController(text: '${line.price}');
    final price = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(AppStrings.editPrice),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            KesField(controller: controller, label: AppStrings.priceLabel),
            const SizedBox(height: 8),
            const Text(AppStrings.priceChangeNote),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text(AppStrings.cancel)),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(KesField.parse(controller.text)),
            child: const Text(AppStrings.ok),
          ),
        ],
      ),
    );
    controller.dispose();
    if (price == null || !mounted) return;
    if (price != line.product.sellingPrice) {
      final approval = await OwnerPinDialog.show(context, OwnerAction.priceOverride);
      if (approval == null) return;
      _approval = approval;
    }
    setState(() => line.price = price);
  }

  Future<void> _pickDate() async {
    final now = ref.read(clockProvider).now();
    final today = EatTime.toEat(now);
    final current = _expected == null ? today : EatTime.toEat(_expected!);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(current.year, current.month, current.day),
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(today.year + 1, today.month, today.day),
    );
    if (picked == null) return;
    // The picker returns a local calendar date; turn it into that EAT day.
    setState(() => _expected = DateTime.utc(picked.year, picked.month, picked.day).subtract(EatTime.offset));
  }

  Future<void> _save() async {
    if (_lines.isEmpty) {
      setState(() => _error = AppStrings.holdNeedsItems);
      return;
    }
    if (_customer == null) {
      setState(() => _error = AppStrings.customerRequired);
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    final user = ref.read(sessionProvider).user;
    if (user == null) return;

    final now = ref.read(clockProvider).now();
    if (_hasOverride && !(_approval?.isValidFor(OwnerAction.priceOverride, now) ?? false)) {
      final approval = await OwnerPinDialog.show(context, OwnerAction.priceOverride);
      if (approval == null || !mounted) return;
      _approval = approval;
    }

    final depositAmount = parseKes(_depositAmount.text) ?? 0;
    final deposit = depositAmount <= 0
        ? null
        : _depositMethod == PaymentMethod.cash
        ? Tender.cash(depositAmount)
        : Tender.mpesa(depositAmount, _depositCode.text, mpesaOverride: _override);

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await ref.read(reservationRepositoryProvider).createReservation(
        NewReservation(
          customerId: _customer!.id,
          lines: [
            for (final l in _lines)
              ReservationLine(
                productId: l.product.id,
                quantity: l.quantity,
                agreedUnitPrice: l.price == l.product.sellingPrice ? null : l.price,
              ),
          ],
          expectedCollectionDate: _expected,
          deposit: deposit,
          priceApproval: _hasOverride ? _approval : null,
          recordedBy: user.id,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(AppStrings.holdCreated)));
      context.pushReplacement('/reservations/$id');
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
    final theme = Theme.of(context);
    final depositAmount = parseKes(_depositAmount.text) ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.newHold)),
      body: Form(
        key: _formKey,
        onChanged: () => setState(() {}),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: ListTile(
                key: const ValueKey('hold-customer'),
                leading: const Icon(Icons.person),
                title: Text(_customer?.name ?? AppStrings.chooseCustomer),
                subtitle: Text(_customer?.phone ?? AppStrings.customerRequired),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final picked = await CustomerPicker.show(context);
                  if (picked != null) setState(() => _customer = picked);
                },
              ),
            ),
            const SizedBox(height: 12),
            Text(AppStrings.holdItems, style: theme.textTheme.titleMedium),
            for (final line in _lines)
              ListTile(
                key: ValueKey('hold-line-${line.product.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(line.product.name),
                subtitle: Text(
                  AppStrings.lineSummary(line.quantity.format(), line.product.unit.label, formatKes(line.price)),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(formatKes(line.lineTotal), style: const TextStyle(fontWeight: FontWeight.w700)),
                    IconButton(
                      tooltip: AppStrings.editQuantity,
                      icon: const Icon(Icons.dialpad),
                      onPressed: () => _editQty(line),
                    ),
                    IconButton(
                      tooltip: AppStrings.editPrice,
                      icon: const Icon(Icons.sell),
                      onPressed: () => _editPrice(line),
                    ),
                    IconButton(
                      tooltip: AppStrings.removeLine,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() => _lines.remove(line)),
                    ),
                  ],
                ),
              ),
            OutlinedButton.icon(
              key: const ValueKey('hold-add-item'),
              onPressed: _addItem,
              icon: const Icon(Icons.add),
              label: const Text(AppStrings.addItem),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(AppStrings.totalLabel, style: theme.textTheme.titleLarge),
                Text(
                  formatKes(_total),
                  key: const ValueKey('hold-total'),
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const Divider(height: 32),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event),
              title: const Text(AppStrings.expectedDateLabel),
              subtitle: Text(_expected == null ? AppStrings.noExpectedDate : EatTime.formatDate(_expected!)),
              trailing: _expected == null
                  ? TextButton(onPressed: _pickDate, child: const Text(AppStrings.pickDate))
                  : IconButton(
                      tooltip: AppStrings.clearDate,
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _expected = null),
                    ),
            ),
            const SizedBox(height: 8),
            Text(AppStrings.depositSection, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            SegmentedButton<PaymentMethod>(
              segments: const [
                ButtonSegment(value: PaymentMethod.cash, label: Text(AppStrings.methodCash)),
                ButtonSegment(value: PaymentMethod.mpesa, label: Text(AppStrings.methodMpesa)),
              ],
              selected: {_depositMethod},
              onSelectionChanged: (s) => setState(() => _depositMethod = s.first),
            ),
            const SizedBox(height: 12),
            KesField(
              key: const ValueKey('hold-deposit'),
              controller: _depositAmount,
              label: AppStrings.depositAmountLabel,
              allowEmpty: true,
            ),
            if (_depositMethod == PaymentMethod.mpesa && depositAmount > 0) ...[
              const SizedBox(height: 12),
              MpesaCodeField(
                key: const ValueKey('hold-deposit-code'),
                controller: _depositCode,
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
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600),
                ),
              ),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('create-hold'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
              onPressed: _busy ? null : _save,
              child: const Text(AppStrings.createHold),
            ),
          ],
        ),
      ),
    );
  }
}
