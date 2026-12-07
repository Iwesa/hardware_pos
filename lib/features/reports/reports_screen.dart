import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../../data/providers.dart';
import '../../data/repositories/report_repository.dart';
import '../../data/services/report_exporter.dart';
import '../../shared/widgets/status_badge.dart';
import '../pos/pos_providers.dart';

@immutable
class ReportQuery {
  const ReportQuery(this.period, this.anchor);

  final ReportPeriod period;

  /// Any instant inside the wanted EAT day or month.
  final DateTime anchor;

  @override
  bool operator ==(Object other) => other is ReportQuery && other.period == period && other.anchor == anchor;

  @override
  int get hashCode => Object.hash(period, anchor);
}

class ReportQueryNotifier extends Notifier<ReportQuery> {
  @override
  ReportQuery build() => ReportQuery(ReportPeriod.day, ref.read(clockProvider).now());

  void setPeriod(ReportPeriod period) => state = ReportQuery(period, state.anchor);

  /// Moves one day or month back (-1) or forward (+1).
  void step(int direction) {
    final a = state.anchor;
    // Day: shift by 24 h (EAT has no DST). Month: noon on the first day of
    // the next month, or noon on the last day of the previous month.
    final next = state.period == ReportPeriod.day
        ? a.add(Duration(days: direction))
        : direction > 0
        ? EatTime.startOfNextMonth(a).add(const Duration(hours: 12))
        : EatTime.startOfMonth(a).subtract(const Duration(hours: 12));
    state = ReportQuery(state.period, next);
  }

  void setAnchor(DateTime anchor) => state = ReportQuery(state.period, anchor);
}

final reportQueryProvider = NotifierProvider<ReportQueryNotifier, ReportQuery>(ReportQueryNotifier.new);

final reportProvider = FutureProvider<PeriodReport>((ref) {
  final query = ref.watch(reportQueryProvider);
  final repo = ref.watch(reportRepositoryProvider);
  return query.period == ReportPeriod.day ? repo.dailyReport(query.anchor) : repo.monthlyReport(query.anchor);
});

/// Daily and monthly cash flow and margin (R17). Owner only (route guard).
class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  Future<void> _export(BuildContext context, WidgetRef ref, PeriodReport r, {required bool pdf}) async {
    final share = ref.read(shareServiceProvider);
    try {
      if (pdf) {
        await share.shareFile(await ReportExporter.toPdf(r), ReportExporter.fileName(r, 'pdf'),
            mimeType: 'application/pdf');
      } else {
        await share.shareFile(
          ReportExporter.toCsvBytes(r),
          ReportExporter.fileName(r, 'csv'),
          mimeType: 'text/csv',
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(describeError(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(reportQueryProvider);
    final notifier = ref.read(reportQueryProvider.notifier);
    final report = ref.watch(reportProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.reportsTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<ReportPeriod>(
            segments: const [
              ButtonSegment(value: ReportPeriod.day, label: Text(AppStrings.periodDay)),
              ButtonSegment(value: ReportPeriod.month, label: Text(AppStrings.periodMonth)),
            ],
            selected: {query.period},
            onSelectionChanged: (s) => notifier.setPeriod(s.first),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              IconButton(
                key: const ValueKey('report-prev'),
                tooltip: AppStrings.previousPeriod,
                icon: const Icon(Icons.chevron_left),
                onPressed: () => notifier.step(-1),
              ),
              Expanded(
                child: Text(
                  report.value?.label ?? '',
                  key: const ValueKey('report-label'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              IconButton(
                key: const ValueKey('report-next'),
                tooltip: AppStrings.nextPeriod,
                icon: const Icon(Icons.chevron_right),
                onPressed: () => notifier.step(1),
              ),
            ],
          ),
          report.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Text(describeError(e)),
            data: (r) => _ReportBody(
              report: r,
              onCsv: () => _export(context, ref, r, pdf: false),
              onPdf: () => _export(context, ref, r, pdf: true),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReportBody extends StatelessWidget {
  const _ReportBody({required this.report, required this.onCsv, required this.onPdf});

  final PeriodReport report;
  final VoidCallback onCsv;
  final VoidCallback onPdf;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final theme = Theme.of(context);
    Widget row(String label, String value, {Key? key, bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(
            value,
            key: key,
            style: strong ? const TextStyle(fontWeight: FontWeight.w800) : const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 4),
      child: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (r.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text(AppStrings.reportEmpty, key: ValueKey('report-empty'), textAlign: TextAlign.center),
          ),
        section(AppStrings.moneyInSection),
        row(AppStrings.colCashIn, formatKes(r.cashIn), key: const ValueKey('report-cash')),
        row(AppStrings.colMpesaIn, formatKes(r.mpesaIn), key: const ValueKey('report-mpesa')),
        row(AppStrings.colNetIn, formatKes(r.netIn), key: const ValueKey('report-net'), strong: true),
        section(AppStrings.salesSection),
        row(AppStrings.colSales, '${r.salesCount}', key: const ValueKey('report-count')),
        row(AppStrings.colRevenue, formatKes(r.revenue), key: const ValueKey('report-revenue')),
        row(AppStrings.colCogs, formatKes(r.cogs), key: const ValueKey('report-cogs')),
        row(AppStrings.colMargin, formatKes(r.margin), key: const ValueKey('report-margin'), strong: true),
        row(AppStrings.colTotalExpenses, formatKes(r.totalExpenses), key: const ValueKey('report-expenses')),
        row(AppStrings.colNetProfit, formatKes(r.netProfit), key: const ValueKey('report-net-profit'), strong: true),
        row(AppStrings.colNetCash, formatKes(r.netCash), key: const ValueKey('report-net-cash')),
        row(AppStrings.unpaidCreditLabel, formatKes(r.unpaidCredit), key: const ValueKey('report-unpaid-credit')),
        Text(AppStrings.unpaidCreditHelp, style: theme.textTheme.bodySmall),
        if (r.period == ReportPeriod.month && r.days.isNotEmpty) ...[
          section(AppStrings.perDaySection),
          for (final d in r.days)
            ListTile(
              key: ValueKey('report-day-${d.day}'),
              contentPadding: EdgeInsets.zero,
              title: Text(d.day),
              subtitle: Text(
                '${AppStrings.colSales}: ${d.salesCount} · ${AppStrings.colMargin}: ${formatKes(d.margin)}'
                ' · ${AppStrings.colExpenses}: ${formatKes(d.expenses)}',
              ),
              trailing: Text(formatKes(d.netIn)),
            ),
        ],
        if (r.period == ReportPeriod.day && r.sales.isNotEmpty) ...[
          section(AppStrings.salesListSection),
          for (final s in r.sales)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.saleNumber),
              subtitle: Text(EatTime.formatDateTime(s.saleDate)),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [Text(formatKes(s.totalAmount)), StatusBadge.sale(context, s.status)],
              ),
            ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                key: const ValueKey('export-csv'),
                onPressed: onCsv,
                icon: const Icon(Icons.table_view),
                label: const Text(AppStrings.exportCsv),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.tonalIcon(
                key: const ValueKey('export-pdf'),
                onPressed: onPdf,
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text(AppStrings.exportPdf),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
