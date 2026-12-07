/// Stock ledger movement types.
///
/// `sale`, `restock`, `adjustment` and `saleReturn` change `current_stock`.
/// `reservationHold` and `reservationRelease` change `reserved_stock`.
enum MovementType {
  sale('sale'),
  restock('restock'),
  adjustment('adjustment'),
  saleReturn('return'),
  reservationHold('reservation_hold'),
  reservationRelease('reservation_release');

  const MovementType(this.dbValue);

  /// Value stored in SQLite. `return` is a Dart keyword, hence the separate name.
  final String dbValue;

  static MovementType fromDbValue(String value) {
    for (final type in values) {
      if (type.dbValue == value) return type;
    }
    throw ArgumentError.value(value, 'value', 'Unknown movement type');
  }
}

enum SaleStatus { completed, partial, credit, cancelled }

enum ReservationStatus { active, collected, cancelled, expired }

enum PaymentMethod { cash, mpesa }

enum ExpenseStatus { active, voided }
