/// Indexes, partial indexes and triggers that Drift annotations cannot express.
/// Executed with `customStatement` in `onCreate`.
abstract final class SchemaSql {
  /// Names that must exist after `onCreate`. Tests assert them.
  static const List<String> indexNames = [
    'idx_sales_sale_date',
    'idx_sales_customer_id',
    'idx_sales_open_fifo',
    'ux_sales_reservation',
    'idx_sale_items_sale',
    'idx_sale_items_product',
    'idx_payments_payment_date',
    'idx_payments_sale',
    'idx_payments_reservation',
    'idx_payments_mpesa_code',
    'ux_payments_mpesa_code',
    'idx_movements_product_time',
    'idx_reservations_status_due',
    'idx_reservations_customer',
    'idx_reservation_items_res',
    'idx_customers_name',
    'idx_customers_phone',
    'idx_products_active_name',
    'ux_products_name_active',
  ];

  /// Every table a valid backup must contain (R20.3).
  static const List<String> tableNames = [
    'shop_users',
    'app_settings',
    'products',
    'stock_movements',
    'customers',
    'sales',
    'sale_items',
    'reservations',
    'reservation_items',
    'payments',
  ];

  static const List<String> triggerNames = [
    'trg_movements_no_update',
    'trg_movements_no_delete',
    'trg_payments_no_delete',
    'trg_payments_immutable',
  ];

  static const List<String> indexesAndTriggers = [
    // Reporting and lookup indexes
    'CREATE INDEX idx_sales_sale_date ON sales(sale_date)',
    'CREATE INDEX idx_sales_customer_id ON sales(customer_id)',
    "CREATE INDEX idx_sales_open_fifo ON sales(customer_id, sale_date, id) "
        "WHERE status IN ('credit','partial')",
    'CREATE UNIQUE INDEX ux_sales_reservation ON sales(reservation_id) '
        'WHERE reservation_id IS NOT NULL',
    'CREATE INDEX idx_sale_items_sale ON sale_items(sale_id)',
    'CREATE INDEX idx_sale_items_product ON sale_items(product_id)',
    'CREATE INDEX idx_payments_payment_date ON payments(payment_date)',
    'CREATE INDEX idx_payments_sale ON payments(sale_id)',
    'CREATE INDEX idx_payments_reservation ON payments(reservation_id)',
    // Lookup index for the duplicate check, includes bulk rows.
    'CREATE INDEX idx_payments_mpesa_code ON payments(mpesa_code) '
        'WHERE mpesa_code IS NOT NULL',
    // R9.7: uniqueness for non-bulk payments only.
    'CREATE UNIQUE INDEX ux_payments_mpesa_code ON payments(mpesa_code) '
        'WHERE mpesa_code IS NOT NULL AND is_bulk_settlement = 0',
    'CREATE INDEX idx_movements_product_time '
        'ON stock_movements(product_id, created_at DESC)',
    'CREATE INDEX idx_reservations_status_due '
        'ON reservations(status, expected_collection_date)',
    'CREATE INDEX idx_reservations_customer ON reservations(customer_id)',
    'CREATE INDEX idx_reservation_items_res ON reservation_items(reservation_id)',
    'CREATE INDEX idx_customers_name ON customers(name COLLATE NOCASE)',
    'CREATE INDEX idx_customers_phone ON customers(phone)',
    'CREATE INDEX idx_products_active_name '
        'ON products(is_active, name COLLATE NOCASE)',
    'CREATE UNIQUE INDEX ux_products_name_active '
        'ON products(name COLLATE NOCASE) WHERE is_active = 1',

    // Append-only ledger (R6.4)
    'CREATE TRIGGER trg_movements_no_update BEFORE UPDATE ON stock_movements '
        "BEGIN SELECT RAISE(ABORT, 'stock_movements is append-only'); END",
    'CREATE TRIGGER trg_movements_no_delete BEFORE DELETE ON stock_movements '
        "BEGIN SELECT RAISE(ABORT, 'stock_movements is append-only'); END",

    // Payments are immutable, except linking a deposit to its sale (R12.3).
    'CREATE TRIGGER trg_payments_no_delete BEFORE DELETE ON payments '
        "BEGIN SELECT RAISE(ABORT, 'payments are immutable'); END",
    'CREATE TRIGGER trg_payments_immutable BEFORE UPDATE ON payments '
        'WHEN NOT (OLD.sale_id IS NULL AND NEW.sale_id IS NOT NULL '
        'AND NEW.id IS OLD.id '
        'AND NEW.reservation_id IS OLD.reservation_id '
        'AND NEW.amount IS OLD.amount '
        'AND NEW.method IS OLD.method '
        'AND NEW.mpesa_code IS OLD.mpesa_code '
        'AND NEW.is_bulk_settlement IS OLD.is_bulk_settlement '
        'AND NEW.payment_date IS OLD.payment_date '
        'AND NEW.recorded_by IS OLD.recorded_by '
        'AND NEW.notes IS OLD.notes) '
        "BEGIN SELECT RAISE(ABORT, 'payments are immutable'); END",
  ];
}
