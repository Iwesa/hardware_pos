import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../../shared/widgets/status_badge.dart';
import '../pos/pos_providers.dart';

/// Latest sales, newest first. Opens the sale detail and receipt.
class SalesListScreen extends ConsumerWidget {
  const SalesListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sales = ref.watch(recentSalesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.recentSales)),
      body: sales.when(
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
      ),
    );
  }
}
