import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/eat_clock.dart';
import '../../data/database/app_database.dart';
import '../../data/database/daos/expense_dao.dart';
import '../../data/providers.dart';
import '../../data/repositories/expense_repository.dart';
import '../../shared/widgets/kes_widgets.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../auth/owner_approval.dart';
import '../auth/session.dart';
import 'expense_providers.dart';

/// Log a new expense, or edit [existing] (Owner PIN on save).
/// Resolves to true when saved.
class ExpenseFormSheet extends ConsumerStatefulWidget {
  const ExpenseFormSheet({super.key, this.existing});

  final ExpenseRow? existing;

  static Future<bool> show(BuildContext context, {ExpenseRow? existing}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ExpenseFormSheet(existing: existing),
    );
    return saved ?? false;
  }

  @override
  ConsumerState<ExpenseFormSheet> createState() => _ExpenseFormSheetState();
}

class _ExpenseFormSheetState extends ConsumerState<ExpenseFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: widget.existing?.expense.amount.toString() ?? '');
  late final _note = TextEditingController(text: widget.existing?.expense.note ?? '');
  late int? _categoryId = widget.existing?.expense.categoryId;
  late PaymentMethod _method = widget.existing?.expense.paymentMethod ?? PaymentMethod.cash;

  /// The chosen EAT calendar day.
  late DateTime _day;
  bool _busy = false;
  String? _error;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final instant = widget.existing?.expense.expenseDate ?? ref.read(clockProvider).now();
    final eat = EatTime.toEat(instant);
    _day = DateTime.utc(eat.year, eat.month, eat.day);
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Today: now. Another day: noon EAT of it. An edit that keeps the day
  /// keeps its original time.
  DateTime _expenseInstant() {
    final now = ref.read(clockProvider).now();
    final original = widget.existing?.expense.expenseDate;
    if (original != null && EatTime.dateKey(original) == _dayKey) return original.toUtc();
    if (EatTime.dateKey(now) == _dayKey) return now;
    return EatTime.noonOf(_day.year, _day.month, _day.day);
  }

  String get _dayKey =>
      '${_day.year}${_day.month.toString().padLeft(2, '0')}${_day.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final today = EatTime.toEat(ref.read(clockProvider).now());
    final last = DateTime(today.year, today.month, today.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_day.year, _day.month, _day.day),
      firstDate: last.subtract(const Duration(days: 366)),
      lastDate: last, // past dates up to today
    );
    if (picked != null) setState(() => _day = DateTime.utc(picked.year, picked.month, picked.day));
  }

  Future<void> _addCategory() async {
    final name = await showDialog<String>(context: context, builder: (_) => const _CategoryNameDialog());
    if (name == null || !mounted) return;
    final approval = await OwnerPinDialog.show(context, OwnerAction.addExpenseCategory);
    if (approval == null || !mounted) return;
    try {
      final id = await ref.read(expenseRepositoryProvider).createCategory(name, approval: approval);
      if (!mounted) return;
      setState(() {
        _categoryId = id;
        _error = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(AppStrings.categoryAdded)));
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final user = ref.read(sessionProvider).user;
    final categoryId = _categoryId;
    if (user == null || categoryId == null) return;
    final repo = ref.read(expenseRepositoryProvider);
    final amount = KesField.parse(_amount.text, allowZero: false)!;

    OwnerApproval? approval;
    if (_isEdit) {
      approval = await OwnerPinDialog.show(context, OwnerAction.editExpense);
      if (approval == null || !mounted) return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_isEdit) {
        await repo.updateExpense(
          widget.existing!.expense.id,
          categoryId: categoryId,
          amount: amount,
          paymentMethod: _method,
          note: _note.text,
          expenseDate: _expenseInstant(),
          approval: approval!,
        );
      } else {
        await repo.createExpense(
          categoryId: categoryId,
          amount: amount,
          paymentMethod: _method,
          note: _note.text,
          expenseDate: _expenseInstant(),
          recordedBy: user.id,
        );
      }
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
    final categories = ref.watch(expenseCategoriesProvider).value ?? const <ExpenseCategory>[];
    final selected = categories.where((c) => c.id == _categoryId).firstOrNull;
    final noteRequired = selected != null && ExpenseRepository.requiresNote(selected);
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.only(left: 16, right: 16, bottom: MediaQuery.of(context).viewInsets.bottom + 16),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_isEdit ? AppStrings.editExpenseTitle : AppStrings.logExpense, style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                key: const ValueKey('expense-category'),
                initialValue: _categoryId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: AppStrings.expenseCategoryLabel),
                items: [
                  for (final c in categories) DropdownMenuItem(value: c.id, child: Text(c.name)),
                ],
                onChanged: (v) => setState(() => _categoryId = v),
                validator: (v) => v == null ? AppStrings.chooseCategory : null,
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('add-category'),
                  onPressed: _busy ? null : _addCategory,
                  icon: const Icon(Icons.add),
                  label: const Text(AppStrings.addExpenseCategory),
                ),
              ),
              KesField(
                key: const ValueKey('expense-amount'),
                controller: _amount,
                label: AppStrings.expenseAmountLabel,
                allowZero: false,
              ),
              const SizedBox(height: 12),
              Text(AppStrings.expenseMethodLabel, style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              SegmentedButton<PaymentMethod>(
                segments: const [
                  ButtonSegment(value: PaymentMethod.cash, label: Text(AppStrings.methodCash)),
                  ButtonSegment(value: PaymentMethod.mpesa, label: Text(AppStrings.methodMpesa)),
                ],
                selected: {_method},
                onSelectionChanged: (s) => setState(() => _method = s.first),
              ),
              ListTile(
                key: const ValueKey('expense-date'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event),
                title: const Text(AppStrings.expenseDateLabel),
                subtitle: Text(EatTime.formatDate(EatTime.noonOf(_day.year, _day.month, _day.day))),
                trailing: const Icon(Icons.edit_calendar),
                onTap: _pickDate,
              ),
              TextFormField(
                key: const ValueKey('expense-note'),
                controller: _note,
                maxLength: ExpenseRepository.noteMaxLength,
                decoration: InputDecoration(
                  labelText: noteRequired ? AppStrings.expenseNoteRequiredLabel : AppStrings.expenseNoteLabel,
                ),
                validator: (v) =>
                    noteRequired && (v ?? '').trim().isEmpty ? AppStrings.expenseNoteRequired : null,
              ),
              if (_isEdit) const Text(AppStrings.expenseOwnerOnlyNote),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600)),
                ),
              const SizedBox(height: 12),
              FilledButton(
                key: const ValueKey('expense-save'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: _busy ? null : _save,
                child: const Text(AppStrings.save),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryNameDialog extends StatefulWidget {
  const _CategoryNameDialog();

  @override
  State<_CategoryNameDialog> createState() => _CategoryNameDialogState();
}

class _CategoryNameDialogState extends State<_CategoryNameDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(AppStrings.newCategoryTitle),
      content: Form(
        key: _formKey,
        child: TextFormField(
          key: const ValueKey('category-name'),
          controller: _name,
          autofocus: true,
          maxLength: ExpenseRepository.categoryNameMaxLength,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: AppStrings.categoryNameLabel),
          validator: (v) => (v ?? '').trim().isEmpty ? AppStrings.expenseCategoryNameRule : null,
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text(AppStrings.cancel)),
        FilledButton(
          key: const ValueKey('category-name-ok'),
          onPressed: () {
            if (_formKey.currentState!.validate()) Navigator.of(context).pop(_name.text.trim());
          },
          child: const Text(AppStrings.ok),
        ),
      ],
    );
  }
}
