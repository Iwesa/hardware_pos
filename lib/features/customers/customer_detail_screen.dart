import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../../data/services/receipt_builder.dart';
import '../../shared/widgets/status_badge.dart';
import 'customer_form_dialog.dart';
import 'customer_providers.dart';

/// Profile: outstanding total, open sales oldest first, recent payments, holds
/// and the debt payment action (R10.6).
class CustomerDetailScreen extends ConsumerWidget {
  const CustomerDetailScreen({super.key, required this.customerId});

  final int customerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customer = ref.watch(customerProvider(customerId)).value;
    final openSales = ref.watch(openSalesProvider(customerId)).value ?? const [];
    final payments = ref.watch(customerPaymentsProvider(customerId)).value ?? const [];
    final holds = ref.watch(customerHoldsProvider(customerId)).value ?? const [];
    final outstanding = openSales.fold<int>(0, (sum, s) => sum + s.balance);
    final theme = Theme.of(context);

    if (customer == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(0, 20, 0, 4),
      child: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(customer.name),
        actions: [
          IconButton(
            key: const ValueKey('edit-customer'),
            tooltip: AppStrings.editCustomer,
            icon: const Icon(Icons.edit),
            onPressed: () => CustomerFormDialog.show(context, existing: customer),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(customer.phone, style: theme.textTheme.titleMedium),
          if (customer.notes != null) Text(customer.notes!),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              title: const Text(AppStrings.outstandingLabel),
              trailing: Text(
                formatKes(outstanding),
                key: const ValueKey('customer-outstanding'),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: outstanding > 0 ? theme.colorScheme.error : null,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('settle-debt'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            onPressed: outstanding > 0 ? () => context.push('/customers/$customerId/settle') : null,
            icon: const Icon(Icons.payments),
            label: const Text(AppStrings.settleDebt),
          ),
          section(AppStrings.openSalesTitle),
          if (openSales.isEmpty) const Text(AppStrings.noOpenSales),
          for (final sale in openSales)
            ListTile(
              key: ValueKey('open-sale-${sale.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(sale.saleNumber),
              subtitle: Text(EatTime.formatDate(sale.saleDate)),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(formatKes(sale.balance), style: const TextStyle(fontWeight: FontWeight.w700)),
                  StatusBadge.sale(context, sale.status),
                ],
              ),
              onTap: () => context.push('/sales/${sale.id}'),
            ),
          section(AppStrings.holdsTitle),
          if (holds.isEmpty) const Text(AppStrings.noHolds),
          for (final hold in holds)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(AppStrings.holdSlipTitle(hold.id)),
              subtitle: Text(AppStrings.reservationStatusLabel(hold.status)),
              trailing: Text(formatKes(hold.depositAmount)),
              onTap: () => context.push('/reservations/${hold.id}'),
            ),
          section(AppStrings.recentPaymentsTitle),
          if (payments.isEmpty) const Text(AppStrings.noPayments),
          for (final p in payments)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(ReceiptBuilder.paymentLabel(p)),
              subtitle: Text(EatTime.formatDateTime(p.paymentDate)),
            ),
        ],
      ),
    );
  }
}
