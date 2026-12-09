import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/utils/eat_clock.dart';
import '../../core/utils/kes.dart';
import '../database/app_database.dart';
import '../repositories/reservation_models.dart';
import '../repositories/sales_models.dart';

/// Builds shareable sale receipts as plain text and PDF (R18). No printing.
abstract final class ReceiptBuilder {
  static const String _rule = '--------------------------------';

  /// One payment as shown on a receipt, e.g. `M-Pesa AB12CD34EF  KES 388`.
  static String paymentLabel(Payment p) {
    final method = p.method == PaymentMethod.cash
        ? AppStrings.methodCash
        : AppStrings.methodMpesa;
    final code = p.mpesaCode == null ? '' : ' ${p.mpesaCode}';
    final kind = p.amount < 0 ? AppStrings.receiptRefund : AppStrings.receiptPaid;
    return '$kind: $method$code  ${formatKes(p.amount.abs())}';
  }

  static String lineDetail(ReceiptLine line) =>
      '  ${line.quantity.format()} ${line.unit.label} x ${formatKes(line.unitPrice)}'
      ' = ${formatKes(line.lineTotal)}';

  static String buildText(SaleReceiptData data) {
    final sale = data.sale;
    final customer = data.customer;
    final cancelled = sale.status == SaleStatus.cancelled;
    final buffer = StringBuffer()
      ..writeln(data.shopName);
    if (data.shopPhone.isNotEmpty) {
      buffer.writeln(AppStrings.receiptPhone(data.shopPhone));
    }
    if (cancelled) buffer.writeln(AppStrings.receiptCancelledBanner);
    buffer
      ..writeln(AppStrings.receiptNumber(sale.saleNumber))
      ..writeln(EatTime.formatDateTime(sale.saleDate))
      ..writeln(AppStrings.receiptServedBy(data.servedBy));
    if (customer != null) {
      buffer.writeln(AppStrings.receiptCustomer(customer.name, customer.phone));
    }
    buffer.writeln(_rule);
    for (final line in data.lines) {
      buffer
        ..writeln(line.productName)
        ..writeln(lineDetail(line));
      if (line.isPriceAdjusted) {
        buffer.writeln('  ${AppStrings.priceAdjustedWas(formatKes(line.originalUnitPrice))}');
      }
    }
    buffer
      ..writeln(_rule)
      ..writeln(AppStrings.receiptTotal(formatKes(sale.totalAmount)));
    for (final payment in data.payments) {
      buffer.writeln(paymentLabel(payment));
    }
    buffer
      ..writeln(AppStrings.receiptAmountPaid(formatKes(sale.amountPaid)))
      ..writeln(AppStrings.receiptBalanceDue(formatKes(sale.balance)));
    if (cancelled) buffer.writeln(AppStrings.receiptCancelledBanner);
    buffer.write(AppStrings.receiptThanks);
    return buffer.toString();
  }

  /// 80 mm wide PDF, suitable for sharing on WhatsApp or email.
  static Future<Uint8List> buildPdf(SaleReceiptData data, {bool compress = true}) {
    final sale = data.sale;
    final customer = data.customer;
    final cancelled = sale.status == SaleStatus.cancelled;
    final doc = pw.Document(
      compress: compress,
      title: AppStrings.receiptNumber(sale.saleNumber),
      creator: AppStrings.appName,
    );

    pw.Widget row(String left, String right, {bool bold = false}) => pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Expanded(
          child: pw.Text(left, style: bold ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null),
        ),
        pw.Text(right, style: bold ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null),
      ],
    );

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.roll80.copyWith(
          marginLeft: 4 * PdfPageFormat.mm,
          marginRight: 4 * PdfPageFormat.mm,
        ),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(
              data.shopName,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
            if (data.shopPhone.isNotEmpty)
              pw.Text(AppStrings.receiptPhone(data.shopPhone), textAlign: pw.TextAlign.center),
            if (cancelled)
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 4),
                child: pw.Text(
                  AppStrings.receiptCancelledBanner,
                  textAlign: pw.TextAlign.center,
                  style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
                ),
              ),
            pw.SizedBox(height: 6),
            pw.Text(AppStrings.receiptNumber(sale.saleNumber)),
            pw.Text(EatTime.formatDateTime(sale.saleDate)),
            pw.Text(AppStrings.receiptServedBy(data.servedBy)),
            if (customer != null)
              pw.Text(AppStrings.receiptCustomer(customer.name, customer.phone)),
            pw.Divider(),
            for (final line in data.lines) ...[
              pw.Text(line.productName, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              row(
                '${line.quantity.format()} ${line.unit.label} x ${formatKes(line.unitPrice)}',
                formatKes(line.lineTotal),
              ),
              if (line.isPriceAdjusted)
                pw.Text(
                  AppStrings.priceAdjustedWas(formatKes(line.originalUnitPrice)),
                  style: const pw.TextStyle(fontSize: 8),
                ),
              pw.SizedBox(height: 3),
            ],
            pw.Divider(),
            row(AppStrings.receiptTotalLabel, formatKes(sale.totalAmount), bold: true),
            for (final payment in data.payments) pw.Text(paymentLabel(payment)),
            row(AppStrings.receiptAmountPaidLabel, formatKes(sale.amountPaid)),
            row(AppStrings.receiptBalanceDueLabel, formatKes(sale.balance), bold: true),
            pw.SizedBox(height: 8),
            pw.Text(AppStrings.receiptThanks, textAlign: pw.TextAlign.center),
          ],
        ),
      ),
    );
    return doc.save();
  }

  /// `receipt_S-20261128-0001.pdf`
  static String pdfFileName(Sale sale) => 'receipt_${sale.saleNumber}.pdf';

  // --- Hold slip (R18.4) ------------------------------------------------------

  static String holdLineDetail(HoldLine line) =>
      '  ${line.quantity.format()} ${line.unit.label} x ${formatKes(line.agreedUnitPrice)}'
      ' = ${formatKes(line.lineTotal)}';

  static String buildHoldSlipText(ReservationDetail d) {
    final r = d.reservation;
    final buffer = StringBuffer()..writeln(d.shopName);
    if (d.shopPhone.isNotEmpty) buffer.writeln(AppStrings.receiptPhone(d.shopPhone));
    buffer
      ..writeln(AppStrings.holdSlipTitle(r.id))
      ..writeln(EatTime.formatDateTime(r.reservationDate))
      ..writeln(AppStrings.receiptServedBy(d.recordedByName))
      ..writeln(AppStrings.receiptCustomer(d.customer.name, d.customer.phone));
    final expected = r.expectedCollectionDate;
    if (expected != null) buffer.writeln(AppStrings.holdCollectBy(EatTime.formatDate(expected)));
    buffer.writeln(_rule);
    for (final line in d.lines) {
      buffer
        ..writeln(line.productName)
        ..writeln(holdLineDetail(line));
    }
    buffer
      ..writeln(_rule)
      ..writeln(AppStrings.receiptTotal(formatKes(d.total)));
    for (final payment in d.payments) {
      buffer.writeln(paymentLabel(payment));
    }
    buffer
      ..writeln(AppStrings.holdDepositPaid(formatKes(d.deposit)))
      ..writeln(AppStrings.holdBalanceExpected(formatKes(d.balanceExpected)))
      ..writeln(AppStrings.holdStatusLine(AppStrings.reservationStatusLabel(r.status)))
      ..write(AppStrings.holdPricesLocked);
    return buffer.toString();
  }

  static Future<Uint8List> buildHoldSlipPdf(ReservationDetail d, {bool compress = true}) {
    final doc = pw.Document(
      compress: compress,
      title: AppStrings.holdSlipTitle(d.reservation.id),
      creator: AppStrings.appName,
    );
    final lines = buildHoldSlipText(d).split('\n');
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.roll80.copyWith(
          marginLeft: 4 * PdfPageFormat.mm,
          marginRight: 4 * PdfPageFormat.mm,
        ),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(
              lines.first,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
            for (final line in lines.skip(1))
              line == _rule ? pw.Divider() : pw.Text(line),
          ],
        ),
      ),
    );
    return doc.save();
  }

  /// `hold_7.pdf`
  static String holdSlipFileName(Reservation r) => 'hold_${r.id}.pdf';
}
