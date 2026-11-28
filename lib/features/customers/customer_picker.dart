import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/phone.dart';
import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import '../../shared/widgets/confirmation_dialog.dart';
import '../pos/pos_providers.dart';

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
                final created = await showDialog<Customer>(
                  context: context,
                  builder: (_) => const _NewCustomerDialog(),
                );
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

class _NewCustomerDialog extends ConsumerStatefulWidget {
  const _NewCustomerDialog();

  @override
  ConsumerState<_NewCustomerDialog> createState() => _NewCustomerDialogState();
}

class _NewCustomerDialogState extends ConsumerState<_NewCustomerDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final repo = ref.read(customerRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Duplicate phone is a warning, not a block (R10.3).
      final sameNumber = await repo.customersWithPhone(_phone.text);
      if (sameNumber.isNotEmpty && mounted) {
        final proceed = await ConfirmationDialog.show(
          context,
          title: AppStrings.newCustomer,
          message: AppStrings.phoneInUse(sameNumber.map((c) => c.name).join(', ')),
          confirmLabel: AppStrings.saveAnyway,
        );
        if (!proceed) {
          setState(() => _busy = false);
          return;
        }
      }
      final id = await repo.createCustomer(name: _name.text, phone: _phone.text);
      final created = await ref.read(appDatabaseProvider).customerDao.byId(id);
      if (mounted) Navigator.of(context).pop(created);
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
      title: const Text(AppStrings.newCustomer),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('customer-name'),
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: AppStrings.customerNameLabel),
              validator: (v) {
                final name = (v ?? '').trim();
                return name.isEmpty || name.length > Validation.customerNameMaxLength
                    ? AppStrings.customerNameRule
                    : null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('customer-phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: AppStrings.customerPhoneLabel),
              validator: (v) => KenyanPhone.normalize(v ?? '') == null ? AppStrings.phoneRule : null,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text(AppStrings.cancel),
        ),
        FilledButton(
          key: const ValueKey('customer-save'),
          onPressed: _busy ? null : _save,
          child: const Text(AppStrings.save),
        ),
      ],
    );
  }
}
