import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../data/database/app_database.dart';
import '../pos/pos_providers.dart';
import 'customer_form_dialog.dart';

/// Search existing customers or add a new one. Resolves to the chosen customer.
abstract final class CustomerPicker {
  static Future<Customer?> show(BuildContext context) => showModalBottomSheet<Customer>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const FractionallySizedBox(heightFactor: 0.9, child: _PickerBody()),
  );
}

class _PickerBody extends ConsumerWidget {
  const _PickerBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customers = ref.watch(customerSearchProvider);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              key: const ValueKey('customer-search'),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: AppStrings.searchCustomers,
              ),
              onChanged: ref.read(customerQueryProvider.notifier).set,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: OutlinedButton.icon(
              key: const ValueKey('new-customer'),
              onPressed: () async {
                final created = await CustomerFormDialog.show(context);
                if (created != null && context.mounted) Navigator.of(context).pop(created);
              },
              icon: const Icon(Icons.person_add),
              label: const Text(AppStrings.newCustomer),
            ),
          ),
          Expanded(
            child: customers.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
              data: (list) => list.isEmpty
                  ? const Center(child: Text(AppStrings.noCustomers))
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, i) => ListTile(
                        key: ValueKey('customer-${list[i].id}'),
                        leading: const Icon(Icons.person),
                        title: Text(list[i].name),
                        subtitle: Text(list[i].phone),
                        onTap: () => Navigator.of(context).pop(list[i]),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
