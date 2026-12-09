import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../../core/utils/sold_items_period.dart';
import '../../data/providers.dart';
import '../../data/repositories/sales_models.dart';
import '../../shared/widgets/status_badge.dart';
import '../pos/pos_providers.dart';

enum SalesTab { receipts, itemsSold }

/// Receipts (latest sales, newest first) and the Items Sold history. Both open
/// the sale detail and receipt.
class SalesListScreen extends ConsumerStatefulWidget {
  const SalesListScreen({super.key});

  @override
  ConsumerState<SalesListScreen> createState() => _SalesListScreenState();
}

class _SalesListScreenState extends ConsumerState<SalesListScreen> {
  SalesTab _tab = SalesTab.receipts;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.recentSales)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: SegmentedButton<SalesTab>(
              key: const ValueKey('sales-tab'),
              style: const ButtonStyle(
                minimumSize: WidgetStatePropertyAll(Size(48, 48)),
              ),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: SalesTab.receipts,
                  label: Text(AppStrings.salesTabReceipts, key: ValueKey('sales-tab-receipts')),
                ),
                ButtonSegment(
                  value: SalesTab.itemsSold,
                  label: Text(AppStrings.salesTabItemsSold, key: ValueKey('sales-tab-items')),
                ),
              ],
              selected: {_tab},
              onSelectionChanged: (selection) => setState(() => _tab = selection.single),
            ),
          ),
          Expanded(
            child: switch (_tab) {
              SalesTab.receipts => const _ReceiptsList(),
              SalesTab.itemsSold => const _ItemsSoldList(),
            },
          ),
        ],
      ),
    );
  }
}

class _ReceiptsList extends ConsumerWidget {
  const _ReceiptsList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sales = ref.watch(recentSalesProvider);
    return sales.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
      data: (list) => list.isEmpty
          ? const Center(child: Text(AppStrings.noSales))
          : ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final sale = list[i];
                return ListTile(
                  key: ValueKey('sale-${sale.id}'),
                  title: Text(sale.saleNumber),
                  subtitle: Text(EatTime.formatDateTime(sale.saleDate)),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(formatKes(sale.totalAmount)),
                      StatusBadge.sale(context, sale.status),
                    ],
                  ),
                  onTap: () => context.push('/sales/${sale.id}'),
                );
              },
            ),
    );
  }
}

class _ItemsSoldList extends ConsumerStatefulWidget {
  const _ItemsSoldList();

  @override
  ConsumerState<_ItemsSoldList> createState() => _ItemsSoldListState();
}

class _ItemsSoldListState extends ConsumerState<_ItemsSoldList> {
  final _search = TextEditingController();
  SoldItemsPeriod _period = SoldItemsPeriod.today;

  static const _labels = {
    SoldItemsPeriod.today: AppStrings.soldPeriodToday,
    SoldItemsPeriod.thisWeek: AppStrings.soldPeriodThisWeek,
    SoldItemsPeriod.thisMonth: AppStrings.soldPeriodThisMonth,
    SoldItemsPeriod.all: AppStrings.soldPeriodAll,
  };

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider).now();
    final items = ref.watch(
      soldItemsProvider((search: _search.text.trim(), from: _period.from(now), to: _period.to(now))),
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const ValueKey('items-sold-search'),
            controller: _search,
            decoration: const InputDecoration(
              labelText: AppStrings.itemsSoldSearchLabel,
              prefixIcon: Icon(Icons.search),
            ),
            textInputAction: TextInputAction.search,
            onChanged: (_) => setState(() {}),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              children: [
                for (final p in SoldItemsPeriod.values)
                  ChoiceChip(
                    key: ValueKey('period-${p.name}'),
                    label: Text(_labels[p]!),
                    selected: _period == p,
                    onSelected: (_) => setState(() => _period = p),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: items.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
            data: (list) => list.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(AppStrings.noItemsSold, textAlign: TextAlign.center),
                    ),
                  )
                : ListView.separated(
                    key: const ValueKey('items-sold-list'),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) => SoldItemTile(item: list[i]),
                  ),
          ),
        ),
      ],
    );
  }
}

/// One sold line. Tapping opens the receipt of its sale.
class SoldItemTile extends StatelessWidget {
  const SoldItemTile({super.key, required this.item});

  final SoldItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      key: ValueKey('sold-item-${item.itemId}'),
      onTap: () => context.push('/sales/${item.saleId}'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Text(item.productName, style: theme.textTheme.titleMedium)),
                  const SizedBox(width: 8),
                  Text(
                    formatKes(item.lineTotal),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              Text(
                AppStrings.lineSummary(
                  item.quantity.format(),
                  item.unit.label,
                  formatKes(item.unitPrice),
                ),
              ),
              if (item.isPriceAdjusted)
                Text(
                  AppStrings.priceAdjustedWas(formatKes(item.originalUnitPrice)),
                  key: ValueKey('sold-item-adjusted-${item.itemId}'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.tertiary),
                ),
              Text(
                '${item.saleNumber}  ${EatTime.formatDateTime(item.saleDate)}',
                style: theme.textTheme.bodySmall,
              ),
              if (item.customerName != null)
                Text(item.customerName!, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}
