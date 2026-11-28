import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/phone.dart';
import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import '../../shared/widgets/confirmation_dialog.dart';

/// Create ([existing] null) or edit a customer. Resolves to the saved row.
/// A phone already used by another customer is a warning only (R10.3).
class CustomerFormDialog extends ConsumerStatefulWidget {
  const CustomerFormDialog({super.key, this.existing});

  final Customer? existing;

  static Future<Customer?> show(BuildContext context, {Customer? existing}) =>
      showDialog<Customer>(context: context, builder: (_) => CustomerFormDialog(existing: existing));

  @override
  ConsumerState<CustomerFormDialog> createState() => _CustomerFormDialogState();
}

class _CustomerFormDialogState extends ConsumerState<CustomerFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _phone = TextEditingController(text: widget.existing?.phone ?? '');
  late final _notes = TextEditingController(text: widget.existing?.notes ?? '');
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final repo = ref.read(customerRepositoryProvider);
    final existing = widget.existing;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final sameNumber = await repo.customersWithPhone(_phone.text, excludeId: existing?.id);
      if (sameNumber.isNotEmpty && mounted) {
        final proceed = await ConfirmationDialog.show(
          context,
          title: existing == null ? AppStrings.newCustomer : AppStrings.editCustomer,
          message: AppStrings.phoneInUse(sameNumber.map((c) => c.name).join(', ')),
          confirmLabel: AppStrings.saveAnyway,
        );
        if (!proceed) {
          setState(() => _busy = false);
          return;
        }
      }
      final int id;
      if (existing == null) {
        id = await repo.createCustomer(name: _name.text, phone: _phone.text, notes: _notes.text);
      } else {
        id = existing.id;
        await repo.updateCustomer(id, name: _name.text, phone: _phone.text, notes: _notes.text);
      }
      final saved = await ref.read(appDatabaseProvider).customerDao.byId(id);
      if (mounted) Navigator.of(context).pop(saved);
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
      title: Text(widget.existing == null ? AppStrings.newCustomer : AppStrings.editCustomer),
      content: SingleChildScrollView(
        child: Form(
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
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('customer-notes'),
                controller: _notes,
                maxLines: 2,
                decoration: const InputDecoration(labelText: AppStrings.notesFieldLabel),
              ),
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
