import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../../data/providers.dart';
import '../../data/repositories/reservation_models.dart';
import '../../data/services/receipt_builder.dart';
import '../../shared/widgets/confirmation_dialog.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../../shared/widgets/tender_dialog.dart';
import '../auth/owner_approval.dart';
import '../auth/session.dart';
import '../pos/pos_providers.dart';
import 'reservation_providers.dart';

/// Hold detail: deposits, collection (conversion), cancellation, deposit
/// refund and the hold slip (R11 to R13, R18.4).
class ReservationDetailScreen extends ConsumerWidget {
  const ReservationDetailScreen({super.key, required this.reservationId});

  final int reservationId;

  void _snack(BuildContext context, String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _addDeposit(BuildContext context, WidgetRef ref, ReservationDetail d) async {
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    final done = await TenderDialog.show(
      context,
      title: AppStrings.addDeposit,
      initialAmount: d.balanceExpected,
      onSubmit: (tender) => ref
          .read(reservationRepositoryProvider)
          .recordDeposit(reservationId, tender!, recordedBy: user.id),
    );
    if (done && context.mounted) _snack(context, AppStrings.depositRecorded);
  }

  Future<void> _convert(BuildContext context, WidgetRef ref, ReservationDetail d) async {
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    int? saleId;
    final done = await TenderDialog.show(
      context,
      title: AppStrings.convertTitle,
      message: AppStrings.convertSummary(
        formatKes(d.total),
        formatKes(d.deposit),
        formatKes(d.balanceExpected),
      ),
      initialAmount: d.balanceExpected,
      amountLabel: AppStrings.pickupPaymentLabel,
      allowZero: true,
      submitLabel: AppStrings.completeSale,
      onSubmit: (tender) async {
        final sale = await ref.read(reservationRepositoryProvider).convertToSale(
          reservationId,
          pickupTenders: [?tender],
          recordedBy: user.id,
        );
        saleId = sale.id;
      },
    );
    if (done && saleId != null && context.mounted) context.push('/sales/$saleId');
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    final ok = await ConfirmationDialog.show(
      context,
      title: AppStrings.cancelHold,
      message: AppStrings.cancelHoldMessage,
      confirmLabel: AppStrings.cancelHold,
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await ref.read(reservationRepositoryProvider).cancelReservation(reservationId, recordedBy: user.id);
      if (context.mounted) _snack(context, AppStrings.holdCancelledMessage);
    } catch (e) {
      if (context.mounted) _snack(context, describeError(e));
    }
  }

  Future<void> _refund(BuildContext context, WidgetRef ref) async {
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    final approval = await OwnerPinDialog.show(context, OwnerAction.refundDeposit);
    if (approval == null || !context.mounted) return;
    try {
      await ref
          .read(reservationRepositoryProvider)
          .refundDeposit(reservationId, approval: approval, recordedBy: user.id);
      if (context.mounted) _snack(context, AppStrings.depositRefunded);
    } catch (e) {
      if (context.mounted) _snack(context, describeError(e));
    }
  }

  Future<void> _share(BuildContext context, WidgetRef ref, ReservationDetail d, {required bool pdf}) async {
    final share = ref.read(shareServiceProvider);
    try {
      if (pdf) {
        await share.shareFile(
          await ReceiptBuilder.buildHoldSlipPdf(d),
          ReceiptBuilder.holdSlipFileName(d.reservation),
          mimeType: 'application/pdf',
        );
      } else {
        await share.shareText(
          ReceiptBuilder.buildHoldSlipText(d),
          subject: AppStrings.holdSlipTitle(d.reservation.id),
        );
      }
    } catch (e) {
      if (context.mounted) _snack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(reservationDetailProvider(reservationId));
    return Scaffold(
      appBar: AppBar(title: Text(AppStrings.holdSlipTitle(reservationId))),
      body: detail.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(describeError(e))),
        data: (d) {
          final r = d.reservation;
          final active = r.status == ReservationStatus.active;
          final released = r.status == ReservationStatus.cancelled || r.status == ReservationStatus.expired;
          final theme = Theme.of(context);
          final expected = r.expectedCollectionDate;

          Widget amountRow(String label, int amount, Key key) => Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: theme.textTheme.titleMedium),
              Text(formatKes(amount), key: key, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ],
          );

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(d.customer.name, style: theme.textTheme.titleLarge),
              Text(d.customer.phone),
              const SizedBox(height: 4),
              Text(
                AppStrings.holdStatusLine(AppStrings.reservationStatusLabel(r.status)),
                key: const ValueKey('hold-status'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (expected != null) Text(AppStrings.holdCollectBy(EatTime.formatDate(expected))),
              const Divider(height: 24),
              for (final line in d.lines)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(line.productName),
                  subtitle: Text(
                    AppStrings.lineSummary(line.quantity.format(), line.unit.label, formatKes(line.agreedUnitPrice)),
                  ),
                  trailing: Text(formatKes(line.lineTotal)),
                ),
              const Divider(height: 24),
              amountRow(AppStrings.totalLabel, d.total, const ValueKey('hold-detail-total')),
              amountRow(AppStrings.depositLabel, d.deposit, const ValueKey('hold-detail-deposit')),
              if (active)
                amountRow(AppStrings.balanceExpectedLabel, d.balanceExpected, const ValueKey('hold-detail-balance')),
              if (released && d.deposit > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    AppStrings.depositHeld(formatKes(d.deposit)),
                    key: const ValueKey('deposit-held'),
                    style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w700),
                  ),
                ),
              const SizedBox(height: 16),
              if (active) ...[
                FilledButton.icon(
                  key: const ValueKey('convert-hold'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: () => _convert(context, ref, d),
                  icon: const Icon(Icons.shopping_bag),
                  label: const Text(AppStrings.convertToSale),
                ),
                const SizedBox(height: 8),
                if (d.balanceExpected > 0)
                  OutlinedButton.icon(
                    key: const ValueKey('add-deposit'),
                    onPressed: () => _addDeposit(context, ref, d),
                    icon: const Icon(Icons.savings),
                    label: const Text(AppStrings.addDeposit),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey('cancel-hold'),
                  style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
                  onPressed: () => _cancel(context, ref),
                  icon: const Icon(Icons.block),
                  label: const Text(AppStrings.cancelHold),
                ),
              ],
              if (released && d.deposit > 0)
                OutlinedButton.icon(
                  key: const ValueKey('refund-deposit'),
                  onPressed: () => _refund(context, ref),
                  icon: const Icon(Icons.undo),
                  label: const Text(AppStrings.refundDeposit),
                ),
              if (d.saleId != null)
                OutlinedButton.icon(
                  key: const ValueKey('view-sale'),
                  onPressed: () => context.push('/sales/${d.saleId}'),
                  icon: const Icon(Icons.receipt),
                  label: const Text(AppStrings.viewSale),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('share-slip'),
                      onPressed: () => _share(context, ref, d, pdf: false),
                      icon: const Icon(Icons.share),
                      label: const Text(AppStrings.shareSlip),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: AppStrings.sharePdf,
                    onPressed: () => _share(context, ref, d, pdf: true),
                    icon: const Icon(Icons.picture_as_pdf),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
