import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../../data/providers.dart';
import '../../data/services/backup_service.dart';
import '../auth/auth_providers.dart';
import '../auth/session.dart';
import '../customers/customer_providers.dart';
import '../inventory/inventory_providers.dart';
import '../reservations/reservation_providers.dart';
import '../settings/backup_providers.dart';
import 'dashboard_providers.dart';

/// Live summary from Drift streams (R16). Margin, reports and the backup
/// reminder are Owner only.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  String _kes(AsyncValue<int> v) => v.hasValue ? formatKes(v.value!) : '...';
  String _count(AsyncValue<int> v) => v.hasValue ? '${v.value}' : '...';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final isOwner = session.isOwner;
    final shop = ref.watch(shopNameProvider).value ?? AppStrings.appName;
    final takings = ref.watch(todayTakingsProvider);
    final salesValue = ref.watch(todaySalesValueProvider);
    final credit = ref.watch(outstandingCreditProvider);
    final lowStock = ref.watch(lowStockCountProvider);
    final holds = ref.watch(activeHoldCountProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(shop),
        actions: [
          IconButton(
            key: const ValueKey('open-expenses'),
            tooltip: AppStrings.openExpenses,
            icon: const Icon(Icons.receipt_long),
            onPressed: () => context.push('/expenses'),
          ),
          if (isOwner)
            IconButton(
              key: const ValueKey('open-reports'),
              tooltip: AppStrings.openReports,
              icon: const Icon(Icons.bar_chart),
              onPressed: () => context.push('/reports'),
            ),
          IconButton(
            key: const ValueKey('open-settings'),
            tooltip: AppStrings.openSettings,
            icon: const Icon(Icons.settings),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            AppStrings.welcome(session.user?.displayName ?? ''),
            style: theme.textTheme.headlineSmall,
          ),
          if (isOwner) const _BackupReminder(),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(AppStrings.takingsToday, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(
                    takings.hasValue ? formatKes(takings.value!.total) : '...',
                    key: const ValueKey('tile-takings-total'),
                    style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${AppStrings.takingsCash}: ${takings.hasValue ? formatKes(takings.value!.cash) : '...'}',
                          key: const ValueKey('tile-takings-cash'),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          '${AppStrings.takingsMpesa}: ${takings.hasValue ? formatKes(takings.value!.mpesa) : '...'}',
                          key: const ValueKey('tile-takings-mpesa'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          // Two columns whose tiles size to their text, so large system font
          // sizes grow the tiles instead of overflowing them (R21.6).
          _TwoColumn(
            children: [
              _Tile(id: 'tile-sales', label: AppStrings.salesToday, value: _kes(salesValue)),
              if (isOwner)
                _Tile(
                  id: 'tile-margin',
                  label: AppStrings.marginToday,
                  value: _kes(ref.watch(todayMarginProvider)),
                ),
              _Tile(
                id: 'tile-expenses',
                label: AppStrings.expensesToday,
                value: _kes(ref.watch(todayExpensesProvider)),
                onTap: () => context.push('/expenses'),
              ),
              // Net profit reveals margin, which is Owner only (R16.6).
              if (isOwner)
                _Tile(
                  id: 'tile-net-profit',
                  label: AppStrings.netProfitToday,
                  value: _kes(ref.watch(todayNetProfitProvider)),
                  onTap: () => context.push('/expenses'),
                ),
              _Tile(
                id: 'tile-credit',
                label: AppStrings.outstandingCredit,
                value: _kes(credit),
                onTap: () {
                  ref.read(customerFilterProvider.notifier).setWithDebtOnly(true);
                  context.go('/customers');
                },
              ),
              _Tile(
                id: 'tile-low-stock',
                label: AppStrings.lowStockTile,
                value: _count(lowStock),
                alert: (lowStock.value ?? 0) > 0,
                onTap: () {
                  ref.read(productFilterProvider.notifier).setLowStockOnly(true);
                  context.go('/inventory');
                },
              ),
              _Tile(
                id: 'tile-holds',
                label: AppStrings.activeHoldsTile,
                value: _count(holds),
                onTap: () {
                  ref.read(holdsActiveOnlyProvider.notifier).set(true);
                  context.go('/reservations');
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TwoColumn extends StatelessWidget {
  const _TwoColumn({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 4.0;
        final width = (constraints.maxWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          children: [for (final child in children) SizedBox(width: width, child: child)],
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  _Tile({required this.id, required this.label, required this.value, this.onTap, this.alert = false})
    : super(key: ValueKey(id));

  final String id;
  final String label;
  final String value;
  final VoidCallback? onTap;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  key: ValueKey('$id-value'),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: alert ? theme.colorScheme.error : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Owner-only nudge when the last backup is missing or over 7 days old (R19.7).
class _BackupReminder extends ConsumerWidget {
  const _BackupReminder();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final last = ref.watch(lastBackupProvider);
    if (!last.hasValue) return const SizedBox.shrink();
    final now = ref.watch(clockProvider).now();
    if (!BackupService.needsReminder(last.value, now)) return const SizedBox.shrink();
    final message = last.value == null
        ? AppStrings.backupReminderNever
        : AppStrings.backupReminderOld(EatTime.formatDate(last.value!));
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: MaterialBanner(
        key: const ValueKey('backup-reminder'),
        content: Text(message),
        leading: const Icon(Icons.backup),
        actions: [
          TextButton(
            onPressed: () async {
              try {
                await ref.read(backupServiceProvider).exportAndShare();
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(describeError(e))));
                }
              }
            },
            child: const Text(AppStrings.backupNow),
          ),
        ],
      ),
    );
  }
}
