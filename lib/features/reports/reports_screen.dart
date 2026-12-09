import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/errors/error_messages.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../../data/providers.dart';
import '../../data/repositories/report_repository.dart';
import '../../data/services/report_exporter.dart';
import '../../shared/widgets/status_badge.dart';
import '../auth/auth_providers.dart';
import '../pos/pos_providers.dart';

@immutable
class ReportQuery {
  const ReportQuery(this.period, this.anchor);

  final ReportPeriodType period;

  /// Any instant inside the wanted EAT day, week or month.
  final DateTime anchor;

  @override
  bool operator ==(Object other) => other is ReportQuery && other.period == period && other.anchor == anchor;

  @override
  int get hashCode => Object.hash(period, anchor);
}

class ReportQueryNotifier extends Notifier<ReportQuery> {
  @override
  ReportQuery build() => ReportQuery(ReportPeriodType.day, ref.read(clockProvider).now());

  /// Switches granularity, keeping the period that contains the current
  /// anchor (never later than now).
  void setPeriod(ReportPeriodType period) {
    final now = ref.read(clockProvider).now();
    final anchor = state.anchor.isAfter(now) ? now : state.anchor;
    state = ReportQuery(period, anchor);
  }

  /// Moves one day, week or month back (-1) or forward (+1). A forward step
  /// from the current period is ignored, so a future period is never shown.
  void step(int direction) {
    final range = ReportRange.of(state.period, state.anchor);
    if (direction > 0) {
      if (range.isLatest(ref.read(clockProvider).now())) return;
      state = ReportQuery(state.period, range.nextAnchor);
    } else {
      state = ReportQuery(state.period, range.previousAnchor);
    }
  }

  void setAnchor(DateTime anchor) => state = ReportQuery(state.period, anchor);
}

final reportQueryProvider = NotifierProvider<ReportQueryNotifier, ReportQuery>(ReportQueryNotifier.new);

final reportProvider = FutureProvider<PeriodReport>((ref) {
  final query = ref.watch(reportQueryProvider);
  return ref.watch(reportRepositoryProvider).report(query.period, query.anchor);
});

/// Daily, weekly and monthly sales, expenses and profit (R17). Owner only
/// (route guard).
class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  Future<void> _export(BuildContext context, WidgetRef ref, PeriodReport r, {required bool pdf}) async {
    final share = ref.read(shareServiceProvider);
    final shopName = ref.read(shopNameProvider).value ?? '';
    try {
      if (pdf) {
        await share.shareFile(
          await ReportExporter.toPdf(r, shopName: shopName),
          ReportExporter.fileName(r, 'pdf'),
          mimeType: 'application/pdf',
        );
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
    final range = ReportRange.of(query.period, query.anchor);
    final isLatest = range.isLatest(ref.watch(clockProvider).now());

    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.reportsTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<ReportPeriodType>(
            key: const ValueKey('report-period-selector'),
            style: SegmentedButton.styleFrom(minimumSize: const Size(0, AppTheme.minTouchTarget)),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: ReportPeriodType.day, label: Text(AppStrings.periodDay)),
              ButtonSegment(value: ReportPeriodType.week, label: Text(AppStrings.periodWeek)),
              ButtonSegment(value: ReportPeriodType.month, label: Text(AppStrings.periodMonth)),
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
                  range.displayLabel,
                  key: const ValueKey('report-label'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              IconButton(
                key: const ValueKey('report-next'),
                tooltip: AppStrings.nextPeriod,
                icon: const Icon(Icons.chevron_right),
                onPressed: isLatest ? null : () => notifier.step(1),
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

final NumberFormat _plain = NumberFormat('#,##0', 'en_US');

/// A large headline figure. [loss] switches to the error colours, a thick
/// border and a "Loss" tag so a negative net profit stands out.
class _HeadlineCard extends StatelessWidget {
  const _HeadlineCard({required this.valueKey, required this.label, required this.value, this.loss = false});

  final Key valueKey;
  final String label;
  final int value;
  final bool loss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final fg = loss ? scheme.onErrorContainer : scheme.onSurface;
    return Card(
      color: loss ? scheme.errorContainer : scheme.surfaceContainerHighest,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: loss ? BorderSide(color: scheme.error, width: 2) : BorderSide.none,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(label, style: text.titleMedium?.copyWith(color: fg))),
                if (loss) ...[
                  Icon(Icons.trending_down, color: fg),
                  const SizedBox(width: 4),
                  Text(
                    AppStrings.netLossTag,
                    key: const ValueKey('report-loss-tag'),
                    style: text.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w800),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Text(
              formatKes(value),
              key: valueKey,
              style: text.headlineSmall?.copyWith(color: fg, fontWeight: FontWeight.w800),
            ),
          ],
        ),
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
          const SizedBox(width: 8),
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
        const SizedBox(height: 8),
        _HeadlineCard(valueKey: const ValueKey('report-margin'), label: AppStrings.colMargin, value: r.grossMargin),
        _HeadlineCard(
          valueKey: const ValueKey('report-expenses'),
          label: AppStrings.headlineExpenses,
          value: r.totalExpenses,
        ),
        _HeadlineCard(
          valueKey: const ValueKey('report-net-profit'),
          label: AppStrings.colNetProfit,
          value: r.netProfit,
          loss: r.netProfit < 0,
        ),
        if (r.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text(AppStrings.reportEmpty, key: ValueKey('report-empty'), textAlign: TextAlign.center),
          ),
        section(AppStrings.expensesByCategorySection),
        if (r.totalExpenses == 0)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(AppStrings.noCategoryExpenses, key: ValueKey('report-no-category-expenses')),
          )
        else
          for (final c in r.expensesByCategory)
            Padding(
              key: ValueKey('report-category-${c.categoryId}'),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(child: Text('${c.categoryName} (${c.count})')),
                  const SizedBox(width: 8),
                  Text(formatKes(c.totalAmount), style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
            ),
        if (r.period != ReportPeriodType.day) ...[
          section(AppStrings.dayByDaySection),
          _DayTable(report: r),
        ],
        section(AppStrings.moneyInSection),
        row(AppStrings.colCashIn, formatKes(r.cashIn), key: const ValueKey('report-cash')),
        row(AppStrings.colMpesaIn, formatKes(r.mpesaIn), key: const ValueKey('report-mpesa')),
        row(AppStrings.colNetIn, formatKes(r.netIn), key: const ValueKey('report-net'), strong: true),
        row(AppStrings.colNetCash, formatKes(r.netCash), key: const ValueKey('report-net-cash')),
        section(AppStrings.salesSection),
        row(AppStrings.colSales, '${r.salesCount}', key: const ValueKey('report-count')),
        row(AppStrings.colRevenue, formatKes(r.revenue), key: const ValueKey('report-revenue')),
        row(AppStrings.colCogs, formatKes(r.cogs), key: const ValueKey('report-cogs')),
        row(AppStrings.unpaidCreditLabel, formatKes(r.unpaidCredit), key: const ValueKey('report-unpaid-credit')),
        Text(AppStrings.unpaidCreditHelp, style: theme.textTheme.bodySmall),
        if (r.period == ReportPeriodType.day && r.sales.isNotEmpty) ...[
          section(AppStrings.salesListSection),
          for (final s in r.sales)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.saleNumber),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(EatTime.formatDateTime(s.saleDate)),
                  if (r.adjustedSaleIds.contains(s.id))
                    Text(
                      AppStrings.priceAdjusted,
                      key: ValueKey('report-sale-adjusted-${s.id}'),
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.tertiary),
                    ),
                ],
              ),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [Text(formatKes(s.totalAmount)), StatusBadge.sale(context, s.status)],
              ),
            ),
        ],
        // Owner review of checkout price changes, for every period.
        if (r.priceAdjustments.isNotEmpty) ...[
          section(AppStrings.priceAdjustmentsSection),
          for (final i in r.priceAdjustments)
            Padding(
              key: ValueKey('report-adjustment-${i.itemId}'),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(i.productName)),
                      const SizedBox(width: 8),
                      Text(formatKes(i.lineTotal), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Text(
                    '${i.saleNumber}  '
                    '${AppStrings.lineSummary(i.quantity.format(), i.unit.label, formatKes(i.unitPrice))}',
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    AppStrings.priceAdjustedWas(formatKes(i.originalUnitPrice)),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.tertiary),
                  ),
                ],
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

/// Date, Sales, Margin, Expenses and Net profit for every day of the week or
/// month, in KES, with a totals row that equals the headline figures.
class _DayTable extends StatelessWidget {
  const _DayTable({required this.report});

  final PeriodReport report;

  static const List<int> _flex = [5, 4, 4, 4, 4];

  Widget _cells(BuildContext context, List<String> cells, {Key? key, bool bold = false, Color? negative}) {
    final base = Theme.of(context).textTheme.bodySmall;
    final style = bold ? base?.copyWith(fontWeight: FontWeight.w800) : base;
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          for (var i = 0; i < cells.length; i++)
            Expanded(
              flex: _flex[i],
              child: Align(
                alignment: i == 0 ? Alignment.centerLeft : Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    cells[i],
                    style: i == 4 && negative != null ? style?.copyWith(color: negative) : style,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return Column(
      key: const ValueKey('report-day-table'),
      children: [
        _cells(context, const [
          AppStrings.colDate,
          AppStrings.colSales,
          AppStrings.colMargin,
          AppStrings.colExpenses,
          AppStrings.colNetProfit,
        ], bold: true),
        const Divider(height: 1),
        for (final d in report.dayRows)
          _cells(
            context,
            [
              DateFormat('EEE d MMM', 'en_US').format(DateTime.parse(d.date)),
              _plain.format(d.netSales),
              _plain.format(d.grossMargin),
              _plain.format(d.expenses),
              _plain.format(d.netProfit),
            ],
            key: ValueKey('report-day-${d.date}'),
            negative: d.netProfit < 0 ? error : null,
          ),
        const Divider(height: 1),
        _cells(
          context,
          [
            AppStrings.colTotal,
            _plain.format(report.revenue),
            _plain.format(report.grossMargin),
            _plain.format(report.totalExpenses),
            _plain.format(report.netProfit),
          ],
          key: const ValueKey('report-day-total'),
          bold: true,
          negative: report.netProfit < 0 ? error : null,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(AppStrings.amountsInKes, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }
}
