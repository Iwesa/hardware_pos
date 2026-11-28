import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/utils/kes.dart';
import 'customer_form_dialog.dart';
import 'customer_providers.dart';

/// Customer directory with outstanding balances (R10.4, R10.5).
class CustomersScreen extends ConsumerWidget {
  const CustomersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(customerFilterProvider);
    final notifier = ref.read(customerFilterProvider.notifier);
    final balances = ref.watch(customerBalancesProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.customersTitle)),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('add-customer'),
        onPressed: () async {
          final created = await CustomerFormDialog.show(context);
          if (created != null && context.mounted) context.push('/customers/${created.id}');
        },
        icon: const Icon(Icons.person_add),
        label: const Text(AppStrings.newCustomer),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: TextField(
              key: const ValueKey('customers-search'),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: AppStrings.searchCustomers,
              ),
              onChanged: notifier.setQuery,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                key: const ValueKey('with-debt'),
                label: const Text(AppStrings.withDebtFilter),
                selected: filter.withDebtOnly,
                onSelected: notifier.setWithDebtOnly,
              ),
            ),
          ),
          Expanded(
            child: balances.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
              data: (list) => list.isEmpty
                  ? const Center(child: Text(AppStrings.noCustomers))
                  : ListView.separated(
                      padding: const EdgeInsets.only(bottom: 96),
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final b = list[i];
                        return ListTile(
                          key: ValueKey('customer-row-${b.customer.id}'),
                          leading: const Icon(Icons.person),
                          title: Text(b.customer.name),
                          subtitle: Text(b.customer.phone),
                          trailing: b.outstanding > 0
                              ? Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(AppStrings.owes, style: theme.textTheme.labelSmall),
                                    Text(
                                      formatKes(b.outstanding),
                                      style: theme.textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: theme.colorScheme.error,
                                      ),
                                    ),
                                  ],
                                )
                              : null,
                          onTap: () => context.push('/customers/${b.customer.id}'),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
