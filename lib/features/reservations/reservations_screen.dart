import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../../data/database/app_database.dart';
import '../customers/customer_providers.dart';
import 'reservation_providers.dart';

class ReservationsScreen extends ConsumerStatefulWidget {
  const ReservationsScreen({super.key});

  @override
  ConsumerState<ReservationsScreen> createState() => _ReservationsScreenState();
}

class _ReservationsScreenState extends ConsumerState<ReservationsScreen> {
  @override
  void initState() {
    super.initState();
    // Opening the Holds screen expires overdue holds (R13.2).
    ref.read(holdExpiryProvider)();
  }

  @override
  Widget build(BuildContext context) {
    final activeOnly = ref.watch(holdsActiveOnlyProvider);
    final list = ref.watch(reservationListProvider);

    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.reservationsTitle)),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('new-hold'),
        onPressed: () => context.push('/reservations/new'),
        icon: const Icon(Icons.add),
        label: const Text(AppStrings.newHold),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text(AppStrings.statusFilterActive)),
                ButtonSegment(value: false, label: Text(AppStrings.statusFilterAll)),
              ],
              selected: {activeOnly},
              onSelectionChanged: (s) => ref.read(holdsActiveOnlyProvider.notifier).set(s.first),
            ),
          ),
          Expanded(
            child: list.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => const Center(child: Text(AppStrings.somethingWentWrong)),
              data: (rows) => rows.isEmpty
                  ? const Center(child: Text(AppStrings.noHolds))
                  : ListView.separated(
                      padding: const EdgeInsets.only(bottom: 96),
                      itemCount: rows.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) => _HoldTile(reservation: rows[i]),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HoldTile extends ConsumerWidget {
  const _HoldTile({required this.reservation});

  final Reservation reservation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customer = ref.watch(customerProvider(reservation.customerId)).value;
    final expected = reservation.expectedCollectionDate;
    final theme = Theme.of(context);
    return ListTile(
      key: ValueKey('hold-${reservation.id}'),
      title: Text('${AppStrings.holdSlipTitle(reservation.id)} · ${customer?.name ?? ''}'),
      subtitle: Text(
        [
          AppStrings.reservationStatusLabel(reservation.status),
          if (expected != null) AppStrings.holdCollectBy(EatTime.formatDate(expected)),
        ].join(' · '),
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(AppStrings.depositLabel, style: theme.textTheme.labelSmall),
          Text(
            formatKes(reservation.depositAmount),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: reservation.status == ReservationStatus.active ? null : theme.disabledColor,
            ),
          ),
        ],
      ),
      onTap: () => context.push('/reservations/${reservation.id}'),
    );
  }
}
