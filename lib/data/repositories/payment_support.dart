import 'package:drift/drift.dart';
import 'package:drift/native.dart' show SqliteException;

import '../../core/constants/app_strings.dart';
import '../../core/constants/domain_enums.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/utils/mpesa_code.dart';
import '../database/app_database.dart';
import 'sales_models.dart';

/// Shared payment rules used by every repository that takes money (R9).
/// Every method here runs inside the caller's transaction.
class PaymentSupport {
  PaymentSupport(this._db);

  final AppDatabase _db;

  /// SQLite's extended result code for a UNIQUE constraint failure.
  static const int _sqliteConstraintUnique = 2067;

  /// Validates [tenders] and returns them with normalized M-Pesa codes.
  ///
  /// Checks: amount above zero; M-Pesa has a valid code (R9.2 to R9.4); cash
  /// has none (R9.10); no code repeats inside the request (R9.6) or already
  /// exists on any payment (R9.5, R9.9).
  Future<List<Tender>> validateTenders(List<Tender> tenders) async {
    final seen = <String>{};
    final result = <Tender>[];
    for (final tender in tenders) {
      if (tender.amount <= 0) {
        throw const ValidationException('amount', AppStrings.tenderAmountRule);
      }
      if (tender.method == PaymentMethod.cash) {
        if (tender.mpesaCode != null && tender.mpesaCode!.trim().isNotEmpty) {
          throw const ValidationException('mpesa_code', AppStrings.cashNoCodeRule);
        }
        result.add(Tender.cash(tender.amount));
        continue;
      }
      final code = MpesaCode.validate(
        tender.mpesaCode ?? '',
        manualOverride: tender.mpesaOverride,
      );
      if (!seen.add(code)) {
        throw DuplicateMpesaCodeException(code, usedBy: AppStrings.usedByThisPayment);
      }
      await ensureCodeUnused(code);
      result.add(Tender.mpesa(tender.amount, code, mpesaOverride: tender.mpesaOverride));
    }
    return result;
  }

  /// Throws [DuplicateMpesaCodeException] if any payment, bulk or not,
  /// already carries [code].
  Future<void> ensureCodeUnused(String code) async {
    final existing = await _db.paymentDao.findByMpesaCode(code);
    if (existing == null) return;
    throw DuplicateMpesaCodeException(code, usedBy: await describePayment(existing));
  }

  /// `sale S-20261128-0001` or `reservation #4`.
  Future<String> describePayment(Payment payment) async {
    final saleId = payment.saleId;
    if (saleId != null) {
      final sale = await _db.saleDao.byId(saleId);
      if (sale != null) return AppStrings.usedBySale(sale.saleNumber);
    }
    final reservationId = payment.reservationId;
    if (reservationId != null) return AppStrings.usedByReservation(reservationId);
    return AppStrings.anotherPayment;
  }

  Future<int> insertTender(
    Tender tender, {
    int? saleId,
    int? reservationId,
    bool isBulkSettlement = false,
    required DateTime now,
    required int recordedBy,
    String? notes,
  }) {
    return _db.paymentDao.insertPayment(
      PaymentsCompanion.insert(
        saleId: Value(saleId),
        reservationId: Value(reservationId),
        amount: tender.amount,
        method: tender.method,
        mpesaCode: Value(tender.mpesaCode),
        isBulkSettlement: Value(isBulkSettlement),
        paymentDate: now,
        recordedBy: recordedBy,
        notes: Value(notes),
      ),
    );
  }

  /// True when [error] is the partial unique index `ux_payments_mpesa_code`
  /// rejecting a repeated non-bulk code.
  static bool isDuplicateMpesaCode(Object error) {
    if (error is! SqliteException) return false;
    final message = '${error.message} ${error.explanation ?? ''}';
    final unique =
        error.extendedResultCode == _sqliteConstraintUnique ||
        message.contains('UNIQUE constraint failed');
    return unique && message.contains('payments.mpesa_code');
  }

  /// Runs [body] and turns an `ux_payments_mpesa_code` violation into
  /// [DuplicateMpesaCodeException] (R9.8). The pre-insert check normally
  /// catches duplicates first; this covers anything that slips past it.
  static Future<T> translateDbErrors<T>(
    Future<T> Function() body, {
    String Function()? codeHint,
  }) async {
    try {
      return await body();
    } catch (error) {
      if (isDuplicateMpesaCode(error)) {
        throw DuplicateMpesaCodeException(codeHint?.call() ?? '');
      }
      rethrow;
    }
  }
}
