import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/errors/error_messages.dart';
import '../../core/theme/status_colors.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../../data/database/daos/expense_dao.dart';
import '../../data/providers.dart';
import '../../shared/widgets/confirmation_dialog.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../../shared/widgets/status_badge.dart';
import '../auth/owner_approval.dart';
import 'expense_form_sheet.dart';
import 'expense_providers.dart';

/// Expenses list with period and category filters. Staff and Owner can log;
/// editing and voiding need the Owner PIN.
class ExpensesScreen extends ConsumerWidget {
  const ExpensesScreen({super.key});

  void _snack(BuildContext context, String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _log(BuildContext context) async {
    final saved = await ExpenseFormSheet.show(context);
    if (saved && context.mounted) _snack(context, AppStrings.expenseSaved);
  }

  Future<void> _openActions(BuildContext context, WidgetRef ref, ExpenseRow row) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('expense-action-edit'),
              leading: const Icon(Icons.edit),
              title: const Text(AppStrings.editExpense),
              onTap: () => Navigator.of(context).pop('edit'),
            ),
            ListTile(
              key: const ValueKey('expense-action-void'),
              leading: Icon(Icons.block, color: Theme.of(context).colorScheme.error),
              title: const Text(AppStrings.voidExpense),
              onTap: () => Navigator.of(context).pop('void'),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(AppStrings.expenseOwnerOnlyNote),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (choice == 'edit') {
      final saved = await ExpenseFormSheet.show(context, existing: row);
      if (saved && context.mounted) _snack(context, AppStrings.expenseUpdated);
    } else if (choice == 'void') {
      final ok = await ConfirmationDialog.show(
        context,
        title: AppStrings.voidExpense,
        message: AppStrings.voidExpenseMessage,
        confirmLabel: AppStrings.voidExpense,
        destructive: true,
      );
      if (!ok || !context.mounted) return;
      final approval = await OwnerPinDialog.show(context, OwnerAction.voidExpense);
      if (approval == null || !context.mounted) return;
      try {
        await ref.read(expenseRepositoryProvider).voidExpense(row.expense.id, approval: approval);
        if (context.mounted) _snack(context, AppStrings.expenseVoided);
      } catch (e) {
        if (context.mounted) _snack(context, describeError(e));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(expenseFilterProvider);
    final notifier = ref.read(expenseFilterProvider.notifier);
    final categories = ref.watch(expenseCategoriesProvider).value ?? const [];
    final list = ref.watch(expenseListProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.expensesTitle)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: SegmentedButton<ExpensePeriod>(
              segments: const [
                ButtonSegment(value: ExpensePeriod.today, label: Text(AppStrings.periodToday)),
                ButtonSegment(value: ExpensePeriod.week, label: Text(AppStrings.periodThisWeek)),
                ButtonSegment(value: ExpensePeriod.month, label: Text(AppStrings.periodThisMonth)),
              ],
              selected: {filter.period},
              onSelectionChanged: (s) => notifier.setPeriod(s.first),
            ),
          ),
          // One scrolling row, so large text sizes do not push the list off screen.
          SingleChildScrollView(
            key: const ValueKey('expense-filter-chips'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              spacing: 8,
              children: [
                ChoiceChip(
                  key: const ValueKey('expense-cat-all'),
                  label: const Text(AppStrings.allCategories),
                  selected: filter.categoryId == null,
                  onSelected: (_) => notifier.setCategory(null),
                ),
                for (final c in categories)
                  ChoiceChip(
                    key: ValueKey('expense-cat-${c.id}'),
                    label: Text(c.name),
                    selected: filter.categoryId == c.id,
                    onSelected: (_) => notifier.setCategory(c.id),
                  ),
                FilterChip(
                  key: const ValueKey('expense-show-voided'),
                  label: const Text(AppStrings.showVoided),
                  selected: filter.includeVoided,
                  onSelected: notifier.setIncludeVoided,
                ),
              ],
            ),
          ),
          Expanded(
            child: list.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
              data: (rows) {
                final total = rows
                    .where((r) => r.expense.status == ExpenseStatus.active)
                    .fold<int>(0, (s, r) => s + r.expense.amount);
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          AppStrings.expensesTotal(formatKes(total)),
                          key: const ValueKey('expenses-total'),
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    Expanded(
                      child: rows.isEmpty
                          ? const Center(child: Text(AppStrings.noExpenses))
                          : ListView.separated(
                              padding: const EdgeInsets.only(bottom: 16),
                              itemCount: rows.length,
                              separatorBuilder: (_, _) => const Divider(height: 1),
                              itemBuilder: (context, i) => _ExpenseTile(
                                row: rows[i],
                                onTap: rows[i].expense.status == ExpenseStatus.active
                                    ? () => _openActions(context, ref, rows[i])
                                    : null,
                              ),
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: FilledButton.icon(
            key: const ValueKey('log-expense'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
            onPressed: () => _log(context),
            icon: const Icon(Icons.add),
            label: const Text(AppStrings.logExpense),
          ),
        ),
      ),
    );
  }
}

class _ExpenseTile extends StatelessWidget {
  const _ExpenseTile({required this.row, this.onTap});

  final ExpenseRow row;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final e = row.expense;
    final theme = Theme.of(context);
    final colors = StatusColors.of(context);
    final voided = e.status == ExpenseStatus.voided;
    final isCash = e.paymentMethod == PaymentMethod.cash;
    return ListTile(
      key: ValueKey('expense-${e.id}'),
      onTap: onTap,
      // The amount sits in the title row, not `trailing`, so at large text
      // sizes the subtitle keeps the full width instead of wrapping word by word.
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(row.categoryName)),
          const SizedBox(width: 8),
          Text(
            formatKes(e.amount),
            key: ValueKey('expense-amount-${e.id}'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              decoration: voided ? TextDecoration.lineThrough : null,
            ),
          ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(EatTime.formatDateTime(e.expenseDate)),
          if (e.note.isNotEmpty) Text(e.note),
          Text(AppStrings.expenseRecordedBy(row.recordedByName), style: theme.textTheme.bodySmall),
          if (voided && row.voidedByName != null)
            Text(AppStrings.expenseVoidedBy(row.voidedByName!), style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              StatusBadge(
                label: isCash ? AppStrings.methodCash : AppStrings.methodMpesa,
                background: isCash ? colors.completed : colors.partial,
                foreground: isCash ? colors.onCompleted : colors.onPartial,
              ),
              if (voided)
                StatusBadge(
                  key: ValueKey('expense-voided-${e.id}'),
                  label: AppStrings.voidedBadge,
                  background: colors.cancelled,
                  foreground: colors.onCancelled,
                ),
            ],
          ),
        ],
      ),
      isThreeLine: true,
    );
  }
}
