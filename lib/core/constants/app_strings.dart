import '../utils/kes.dart';
import '../utils/stock_qty.dart';
import 'domain_enums.dart';
import 'roles.dart';

/// All user-facing strings. Widgets and error mappers read from here.
abstract final class AppStrings {
  static const String appName = 'Hardware POS';

  // --- Common ---------------------------------------------------------------
  static const String ok = 'OK';
  static const String cancel = 'Cancel';
  static const String confirm = 'Confirm';
  static const String save = 'Save';
  static const String retry = 'Retry';
  static const String loading = 'Loading...';
  static const String saved = 'Saved.';
  static const String somethingWentWrong =
      'Something went wrong. Please try again.';

  // --- Navigation -----------------------------------------------------------
  static const String navDashboard = 'Dashboard';
  static const String navInventory = 'Inventory';
  static const String navSettings = 'Settings';

  // --- Errors (R21.9) -------------------------------------------------------
  static String insufficientStock({
    required String productName,
    required String unit,
    required StockQty available,
    required StockQty requested,
  }) =>
      'Only ${available.format()} $unit of $productName available. '
      'You asked for ${requested.format()}.';

  static String insufficientStockShort({
    required StockQty available,
    required StockQty requested,
  }) =>
      'Only ${available.format()} available. You asked for ${requested.format()}.';

  static String duplicateMpesaCode(String code, String usedBy) =>
      'M-Pesa code $code was already used on $usedBy.';

  static const String invalidMpesaCode =
      'M-Pesa code must be 10 letters or digits. '
      'Use manual entry for bank transfers.';

  static const String incorrectOwnerPin = 'Incorrect Owner PIN.';
  static const String incorrectPin = 'Incorrect PIN.';
  static const String approvalExpired = 'Approval expired. Try again.';
  static const String approvalInvalid =
      'Owner approval is not valid for this action.';
  static const String ownerApprovalRequired = 'Owner approval is required.';
  static String lockedOut(Duration remaining) {
    final minutes = remaining.inMinutes.toString().padLeft(2, '0');
    final seconds = (remaining.inSeconds % 60).toString().padLeft(2, '0');
    return 'Locked. Try again in $minutes:$seconds.';
  }

  static const String customerRequired =
      'Select a customer for credit sales and holds.';

  static String overpayment(int outstanding) =>
      'Amount is more than the ${formatKes(outstanding)} owed.';

  static String invalidTransition(String entity, String status) =>
      'This $entity is already $status.';

  static String backupInvalid(String reason) =>
      'Backup or restore failed: $reason.';

  static String notFound(String entity) => '$entity was not found.';

  // --- Validation -----------------------------------------------------------
  static const String pinRule = 'PIN must be 4 to 6 digits.';
  static const String pinMismatch = 'The PINs do not match.';
  static const String quantityRule =
      'Enter a quantity with at most 3 decimal places.';
  static const String wholeQuantityRule = 'This unit is sold in whole numbers.';
  static const String quantityNotZero = 'Quantity must be more than zero.';
  static const String shopNameRule = 'Enter the shop name (up to 80 characters).';
  static const String phoneRule =
      'Enter a valid Kenyan phone number, like 0712 345 678.';
  static const String setupAlreadyDone = 'Setup is already complete.';
  static const String productNameRule =
      'Enter a product name (up to 80 characters).';
  static const String productNameTaken =
      'An active product with this name already exists.';
  static const String costPriceRule = 'Enter a cost price of 0 or more.';
  static const String sellingPriceRule = 'Enter a selling price above 0.';
  static const String reasonRule = 'Enter a reason (up to 200 characters).';
  static const String unitLockedRule =
      'The unit cannot change once the product has stock history.';
  static const String deactivateReservedRule =
      'Release held stock before deactivating this product.';
  static const String openingStockReason = 'Opening stock';
  static const String amountRule = 'Enter a whole amount in KES.';

  // --- Setup ----------------------------------------------------------------
  static const String setupTitle = 'Set up your shop';
  static const String setupIntro =
      'Enter your shop details and choose a PIN for the Owner and for Staff.';
  static const String shopNameLabel = 'Shop name';
  static const String shopPhoneLabel = 'Shop phone';
  static const String ownerPinLabel = 'Owner PIN (4 to 6 digits)';
  static const String confirmOwnerPinLabel = 'Confirm Owner PIN';
  static const String staffPinLabel = 'Staff PIN (4 to 6 digits)';
  static const String confirmStaffPinLabel = 'Confirm Staff PIN';
  static const String finishSetup = 'Finish setup';

  // --- Lock and sign-in -----------------------------------------------------
  static const String lockTitle = 'Welcome back';
  static const String chooseProfile = 'Who is using the till?';
  static String enterPinFor(Role role) => 'Enter ${role.label} PIN';
  static const String unlock = 'Unlock';
  static const String signIn = 'Sign in';
  static const String switchProfile = 'Switch profile';
  static const String useBiometric = 'Use fingerprint or face';
  static const String biometricReason = 'Unlock Hardware POS';
  static const String pinKeypadLabel = 'PIN keypad';
  static const String backspace = 'Delete last digit';
  static const String decimalPoint = 'Decimal point';
  static String pinDigitsEntered(int count) => '$count digits entered';
  static const String kesPrefix = 'KES ';
  static const String anotherPayment = 'another payment';

  // --- Owner approval -------------------------------------------------------
  static const String ownerApprovalTitle = 'Owner approval needed';
  static String ownerApprovalMessage(String action) =>
      'Enter the Owner PIN to $action.';
  static const String approve = 'Approve';
  static const String actionChangePrice = 'change prices';
  static const String actionNegativeAdjustment = 'remove stock';
  static const String actionPriceOverride = 'sell at a different price';
  static const String actionCancelSale = 'cancel this sale';
  static const String actionRefundDeposit = 'refund this deposit';
  static const String actionRestoreBackup = 'restore a backup';
  static const String actionResetStaffPin = 'reset the Staff PIN';
  static const String actionAddExpenseCategory = 'add an expense category';
  static const String actionEditExpense = 'edit this expense';
  static const String actionVoidExpense = 'void this expense';

  // --- Expenses ---------------------------------------------------------------
  static const String expensesTitle = 'Expenses';
  static const String openExpenses = 'Expenses';
  static const String logExpense = 'Log expense';
  static const String editExpenseTitle = 'Edit expense';
  static const String expenseCategoryLabel = 'Category';
  static const String addExpenseCategory = 'Add category';
  static const String newCategoryTitle = 'New expense category';
  static const String categoryNameLabel = 'Category name';
  static const String expenseAmountLabel = 'Amount (KES)';
  static const String expenseMethodLabel = 'Paid with';
  static const String expenseDateLabel = 'Date';
  static const String expenseNoteLabel = 'Note (optional)';
  static const String expenseNoteRequiredLabel = 'Note (required for Other)';
  static const String periodToday = 'Today';
  static const String periodThisWeek = 'This week';
  static const String periodThisMonth = 'This month';
  static const String allCategories = 'All';
  static const String showVoided = 'Show voided';
  static const String noExpenses = 'No expenses in this period.';
  static const String voidedBadge = 'VOIDED';
  static const String expenseSaved = 'Expense saved.';
  static const String expenseUpdated = 'Expense updated.';
  static const String expenseVoided = 'Expense voided.';
  static const String categoryAdded = 'Category added.';
  static const String voidExpense = 'Void expense';
  static const String voidExpenseMessage =
      'The expense stays in the history but no longer counts in cash or profit.';
  static const String editExpense = 'Edit expense';
  static const String expenseActionsTitle = 'Expense';
  static const String expenseOwnerOnlyNote = 'Editing and voiding need the Owner PIN.';
  static String expensesTotal(String amount) => 'Total: $amount';
  static String expenseRecordedBy(String name) => 'Recorded by $name';
  static String expenseVoidedBy(String name) => 'Voided by $name';
  static const String expensesToday = "Today's expenses";
  static const String netProfitToday = 'Net profit today';
  static const String entityExpense = 'expense';
  static const String entityExpenseCategory = 'expense category';
  static const String expenseAmountRule = 'Enter an amount above KES 0.';
  static const String expenseFutureDateRule = 'The date cannot be after today.';
  static const String expenseNoteRequired = 'Add a note saying what this expense was for.';
  static const String expenseNoteTooLong = 'Keep the note under 200 characters.';
  static const String expenseCategoryNameRule = 'Enter a category name (up to 40 characters).';
  static const String expenseCategoryTaken = 'A category with this name already exists.';
  static const String chooseCategory = 'Choose a category.';

  // --- Dashboard ------------------------------------------------------------
  static const String dashboardTitle = 'Dashboard';
  static String welcome(String name) => 'Hello, $name';
  static const String dashboardComingSoon =
      'Today\'s takings, credit and stock alerts will appear here.';

  // --- Inventory ------------------------------------------------------------
  static const String inventoryTitle = 'Inventory';
  static const String searchProducts = 'Search products';
  static const String showInactive = 'Show inactive';
  static const String lowStockFilter = 'Low stock';
  static const String addProduct = 'Add product';
  static const String noProducts = 'No products found.';
  static const String lowStockBadge = 'Low stock';
  static const String inactiveBadge = 'Inactive';
  static String availableLabel(String qty, String unit) => '$qty $unit available';
  static const String onHand = 'On hand';
  static const String reservedLabel = 'Reserved';
  static const String availableTitle = 'Available';
  static const String minLevelLabel = 'Low-stock level';
  static const String costPriceLabel = 'Cost price (KES)';
  static const String sellingPriceLabel = 'Selling price (KES)';
  static const String productTitle = 'Product';
  static const String newProductTitle = 'New product';
  static const String editProductTitle = 'Edit product';
  static const String nameLabel = 'Name';
  static const String categoryLabel = 'Category (optional)';
  static const String unitLabel = 'Unit';
  static const String openingStockLabel = 'Opening stock';
  static const String minStockLabel = 'Low-stock level';
  static const String notesLabel = 'Notes (optional)';
  static const String activeLabel = 'Active (shown in POS)';
  static const String restock = 'Restock';
  static const String adjustStock = 'Adjust stock';
  static const String stockHistory = 'Stock history';
  static const String edit = 'Edit';
  static const String quantityLabel = 'Quantity';
  static const String reasonLabel = 'Reason';
  static const String reasonOptionalLabel = 'Reason (optional)';
  static const String addStock = 'Add stock';
  static const String removeStock = 'Remove stock';
  static const String restockDone = 'Stock added.';
  static const String adjustmentDone = 'Stock adjusted.';
  static const String noMovements = 'No stock movements yet.';
  static const String loadMore = 'Load more';
  static const String removeStockNote =
      'Removing stock needs the Owner PIN.';
  static const String priceChangeNote = 'Changing prices needs the Owner PIN.';
  static String recordedByAt(String name, String time) => '$name, $time';
  static const String unknownUser = 'Unknown';

  static String movementLabel(MovementType type) => switch (type) {
    MovementType.sale => 'Sale',
    MovementType.restock => 'Restock',
    MovementType.adjustment => 'Adjustment',
    MovementType.saleReturn => 'Return',
    MovementType.reservationHold => 'Held for customer',
    MovementType.reservationRelease => 'Hold released',
  };

  // --- Sales rules ----------------------------------------------------------
  static const String cartEmpty = 'Add at least one item.';
  static const String duplicateCartLine =
      'Each product can appear only once in a sale.';
  static const String tenderAmountRule = 'Each payment must be more than KES 0.';
  static const String cashNoCodeRule = 'Cash payments do not take an M-Pesa code.';
  static const String saleTotalRule = 'The sale total must be more than KES 0.';
  static const String usedByThisPayment = 'another line of this payment';
  static String usedBySale(String saleNumber) => 'sale $saleNumber';
  static String usedByReservation(int id) => 'reservation #$id';
  static const String entitySale = 'sale';
  static String saleCancelledReason(String reason) => 'Sale cancelled: $reason';
  static String refundOfPayment(int paymentId) => 'Refund of payment #$paymentId';
  static const String customerNameRule =
      'Enter the customer name (up to 80 characters).';
  static const String entityCustomer = 'customer';
  static const String entityReservation = 'hold';
  static const String collectionDateRule = 'The collection date cannot be in the past.';
  static const String holdCancelledReason = 'Hold cancelled';
  static const String holdExpiredReason = 'Hold expired';
  static const String refundedState = 'refunded';
  static const String noDepositToRefund = 'There is no deposit to refund.';

  // --- POS ------------------------------------------------------------------
  static const String navSell = 'Sell';
  static const String posTitle = 'Sell';
  static const String recentSales = 'Recent sales';
  static const String viewCart = 'View cart';
  static String cartSummary(int lines, String total) =>
      '$lines ${lines == 1 ? 'item' : 'items'} · $total';
  static const String cartTitle = 'Cart';
  static const String cartIsEmpty = 'The cart is empty. Tap a product to add it.';
  static const String checkout = 'Checkout';
  static const String removeLine = 'Remove';
  static const String editQuantity = 'Quantity';
  static const String editPrice = 'Change price';
  static const String priceLabel = 'Unit price (KES)';
  static const String clearCart = 'Clear cart';
  static String lineSummary(String qty, String unit, String price) =>
      '$qty $unit x $price';
  static String overAvailable(String available, String unit) =>
      'Only $available $unit available.';
  static const String outOfStock = 'Out of stock';
  static const String fixStockProblems =
      'Reduce quantities that are more than the stock available.';

  // --- Checkout -------------------------------------------------------------
  static const String checkoutTitle = 'Checkout';
  static const String totalLabel = 'Total';
  static const String customerLabel = 'Customer';
  static const String noCustomer = 'No customer (walk-in)';
  static const String chooseCustomer = 'Choose customer';
  static const String changeCustomer = 'Change';
  static const String removeCustomer = 'Remove customer';
  static const String cashTenderedLabel = 'Cash received (KES)';
  static const String mpesaAmountLabel = 'M-Pesa amount (KES)';
  static const String mpesaCodeLabel = 'M-Pesa code';
  static const String mpesaOverrideLabel = 'Bank or paybill transfer (code not 10 characters)';
  static const String addMpesa = 'Add M-Pesa payment';
  static const String removeMpesa = 'Remove M-Pesa payment';
  static const String paidLabel = 'Paid';
  static const String changeDueLabel = 'Change due';
  static const String balanceLabel = 'Balance (credit)';
  static const String completeSale = 'Complete sale';
  static String mpesaExceedsTotal(String total) =>
      'M-Pesa payments are more than the total of $total.';
  static const String creditNeedsCustomer =
      'Choose a customer to leave a balance on credit.';
  static const String methodCash = 'Cash';
  static const String methodMpesa = 'M-Pesa';

  // --- Customers ------------------------------------------------------------
  static const String searchCustomers = 'Search by name or phone';
  static const String newCustomer = 'New customer';
  static const String customerNameLabel = 'Customer name';
  static const String customerPhoneLabel = 'Phone';
  static const String noCustomers = 'No customers found.';
  static String phoneInUse(String names) =>
      'This phone number is already saved for $names. Save anyway?';
  static const String saveAnyway = 'Save anyway';

  // --- Receipt and sale detail ----------------------------------------------
  static const String receiptTitle = 'Receipt';
  static const String shareText = 'Share text';
  static const String sharePdf = 'Share PDF';
  static const String payBalance = 'Record payment';
  static const String cancelSale = 'Cancel sale';
  static const String cancelSaleReason = 'Reason for cancelling';
  static const String saleCancelled = 'Sale cancelled. Stock returned and payments refunded.';
  static const String paymentRecorded = 'Payment recorded.';
  static const String paymentMethodLabel = 'Method';
  static const String amountLabel = 'Amount (KES)';
  static const String noSales = 'No sales yet.';
  static String receiptPhone(String phone) => 'Tel: $phone';
  static String receiptNumber(String number) => 'Receipt $number';
  static String receiptServedBy(String name) => 'Served by: $name';
  static String receiptCustomer(String name, String phone) => 'Customer: $name ($phone)';
  static String receiptTotal(String amount) => 'Total: $amount';
  static String receiptAmountPaid(String amount) => 'Amount paid: $amount';
  static String receiptBalanceDue(String amount) => 'Balance due: $amount';
  static const String receiptTotalLabel = 'Total';
  static const String receiptAmountPaidLabel = 'Amount paid';
  static const String receiptBalanceDueLabel = 'Balance due';
  static const String receiptPaid = 'Paid';
  static const String receiptRefund = 'Refund';
  static const String receiptCancelledBanner = '*** CANCELLED ***';
  static const String receiptThanks = 'Thank you for your business.';

  // --- Navigation (Phase 4) ---------------------------------------------------
  static const String navHolds = 'Holds';
  static const String navCustomers = 'Customers';
  static const String openSettings = 'Settings';

  // --- Customers --------------------------------------------------------------
  static const String customersTitle = 'Customers';
  static const String withDebtFilter = 'With debt';
  static const String owes = 'Owes';
  static const String noDebt = 'Nothing owed';
  static const String outstandingLabel = 'Outstanding';
  static const String openSalesTitle = 'Unpaid sales (oldest first)';
  static const String noOpenSales = 'No unpaid sales.';
  static const String recentPaymentsTitle = 'Recent payments';
  static const String noPayments = 'No payments yet.';
  static const String holdsTitle = 'Holds';
  static const String editCustomer = 'Edit customer';
  static const String settleDebt = 'Record debt payment';
  static const String settleTitle = 'Debt payment';
  static const String settleIntro =
      'The payment clears the oldest unpaid sales first.';
  static const String allocationPreview = 'Will be applied to';
  static const String allocationDone = 'Payment applied';
  static String allocationLine(String saleNumber, String amount, String status) =>
      '$saleNumber: $amount ($status)';
  static String remainingOwed(String amount) => 'Still owed: $amount';
  static String amountOver(String outstanding) =>
      'The customer owes $outstanding. Enter that amount or less.';
  static const String recordPayment = 'Record payment';
  static const String customerSaved = 'Customer saved.';
  static const String notesFieldLabel = 'Notes (optional)';

  // --- Reservations -------------------------------------------------------------
  static const String reservationsTitle = 'Holds';
  static const String newHold = 'New hold';
  static const String noHolds = 'No holds.';
  static const String holdItems = 'Items';
  static const String addItem = 'Add item';
  static const String chooseProduct = 'Choose product';
  static const String expectedDateLabel = 'Collect by (optional)';
  static const String noExpectedDate = 'No collection date';
  static const String pickDate = 'Pick date';
  static const String clearDate = 'Clear date';
  static const String depositSection = 'Deposit (optional)';
  static const String noDeposit = 'No deposit';
  static const String depositAmountLabel = 'Deposit (KES)';
  static const String createHold = 'Create hold';
  static const String holdCreated = 'Hold created.';
  static const String holdNeedsItems = 'Add at least one item.';
  static const String addDeposit = 'Add deposit';
  static const String convertToSale = 'Customer collected: make sale';
  static const String convertTitle = 'Collect and make sale';
  static String convertSummary(String total, String deposit, String due) =>
      'Total $total. Deposit paid $deposit. Due now $due.';
  static const String pickupPaymentLabel = 'Payment now (KES, 0 for none)';
  static const String cancelHold = 'Cancel hold';
  static const String cancelHoldMessage =
      'Release the held stock? Any deposit stays recorded until refunded.';
  static const String holdCancelledMessage = 'Hold cancelled. Stock released.';
  static const String refundDeposit = 'Refund deposit';
  static String depositHeld(String amount) => 'Deposit held: $amount, refund available';
  static const String depositRefunded = 'Deposit refunded.';
  static const String depositRecorded = 'Deposit recorded.';
  static const String shareSlip = 'Share hold slip';
  static const String viewSale = 'View sale';
  static const String statusFilterActive = 'Active';
  static const String statusFilterAll = 'All';
  static String holdSlipTitle(int id) => 'Hold #$id';
  static String holdCollectBy(String date) => 'Collect by: $date';
  static String holdDepositPaid(String amount) => 'Deposit paid: $amount';
  static String holdBalanceExpected(String amount) => 'Balance on collection: $amount';
  static String holdStatusLine(String status) => 'Status: $status';
  static const String holdPricesLocked = 'Prices are locked until collection.';
  static String holdListSubtitle(String customer, String total) => '$customer · $total';
  static const String depositLabel = 'Deposit';
  static const String balanceExpectedLabel = 'Balance on collection';
  static String reservationStatusLabel(ReservationStatus status) => switch (status) {
    ReservationStatus.active => 'Active',
    ReservationStatus.collected => 'Collected',
    ReservationStatus.cancelled => 'Cancelled',
    ReservationStatus.expired => 'Expired',
  };

  static String saleStatusLabel(SaleStatus status) => switch (status) {
    SaleStatus.completed => 'Paid',
    SaleStatus.partial => 'Part paid',
    SaleStatus.credit => 'Credit',
    SaleStatus.cancelled => 'Cancelled',
  };

  // --- Dashboard (Phase 5) ------------------------------------------------------
  static const String takingsToday = "Today's net money (after expenses)";
  static const String takingsCash = 'Cash';
  static const String takingsMpesa = 'M-Pesa';
  static const String takingsTotal = 'Total';
  static const String salesToday = 'Sales today';
  static const String marginToday = 'Gross margin today';
  static const String outstandingCredit = 'Customers owe';
  static const String lowStockTile = 'Low stock items';
  static const String activeHoldsTile = 'Active holds';
  static const String openReports = 'Reports';
  static const String backupReminderNever = 'No backup yet. Back up the shop data now.';
  static String backupReminderOld(String date) =>
      'Last backup was on $date. Back up the shop data now.';
  static const String backupNow = 'Back up now';

  // --- Reports ------------------------------------------------------------------
  static const String reportsTitle = 'Reports';
  static const String reportDaily = 'Daily report';
  static const String reportMonthly = 'Monthly report';
  static const String periodDay = 'Daily';
  static const String periodWeek = 'Weekly';
  static const String periodMonth = 'Monthly';
  static const String reportWeekly = 'Weekly report';
  static const String headlineExpenses = 'Total active expenses';
  static const String netLossTag = 'Loss';
  static const String expensesByCategorySection = 'Expenses by category';
  static const String noCategoryExpenses = 'No active expenses in this period.';
  static const String dayByDaySection = 'Day-by-day summary';
  static const String colCount = 'Count';
  static const String amountsInKes = 'Amounts in KES.';
  static const String colCategoryTotal = 'Total';
  static String reportPeriodLine(String span) => 'Period (EAT): $span';
  static String reportPageOf(int page, int pages) => 'Page $page of $pages';
  static String reportTitle(String kind, String label) => '$kind $label';
  static const String previousPeriod = 'Previous';
  static const String nextPeriod = 'Next';
  static const String reportEmpty = 'No sales or payments in this period.';
  static const String exportCsv = 'Export CSV';
  static const String exportPdf = 'Export PDF';
  static const String moneyInSection = 'Money in (by payment date)';
  static const String salesSection = 'Sales (by sale date)';
  static const String perDaySection = 'Per day';
  static const String salesListSection = 'Sales';
  static const String colDate = 'Date';
  static const String colSales = 'Sales';
  static const String colRevenue = 'Revenue';
  static const String colCogs = 'Cost of goods';
  static const String colMargin = 'Gross margin';
  static const String colCashIn = 'Cash in';
  static const String colMpesaIn = 'M-Pesa in';
  static const String colNetIn = 'Net money in';
  static const String colSaleNumber = 'Sale';
  static const String colDateTime = 'Date and time';
  static const String colStatus = 'Status';
  static const String colTotal = 'Total';
  static const String colPaid = 'Paid';
  static const String colBalance = 'Balance';
  static const String colExpenses = 'Expenses';
  static const String colTotalExpenses = 'Total expenses';
  static const String colNetProfit = 'Net profit';
  static const String colNetCash = 'Net money after expenses';
  static const String colCategory = 'Category';
  static const String colMethod = 'Method';
  static const String colAmount = 'Amount';
  static const String colNote = 'Note';
  static const String colRecordedBy = 'Recorded by';
  static const String expensesSection = 'Expenses';

  /// Period credit metric: what is still unpaid now on sales made in the
  /// period, not all credit given or all debt outstanding.
  static const String unpaidCreditLabel = "Unpaid credit from this period's sales";
  static const String unpaidCreditHelp =
      'What customers still owe today on sales made in this period. '
      'Debt payments received since then are already deducted.';

  // --- Backup and restore ---------------------------------------------------------
  static const String backupSection = 'Backup';
  static const String backupExport = 'Share backup';
  static const String backupSaveToDevice = 'Save to device';
  static const String backupSaveToDeviceHint = 'Downloads, SD card or USB drive';
  static const String backupSaveDialogTitle = 'Save Hardware POS backup';
  static const String backupSaved = 'Backup saved to this device.';
  static const String backupRestore = 'Restore from backup';
  static String backupLast(String when) => 'Last backup: $when';
  static const String backupNeverDone = 'Never backed up';
  static const String backupDone = 'Backup created and shared.';
  static const String backupWriteFailed = 'the backup could not be written';
  static String backupCheckFailed(String detail) => 'the integrity check failed ($detail)';
  static const String backupNotSqlite = 'it is not a Hardware POS backup';
  static const String backupBrokenLinks = 'it contains broken links between records';
  static const String backupNewerVersion =
      'it was made by a newer version of the app. Update the app first';
  static String backupMissingTables(String names) => 'it is missing tables ($names)';
  static const String backupNoOwner = 'it does not have exactly one Owner profile';
  static const String backupRestoreRolledBack =
      'the restored data could not be opened, so your previous data was put back';
  static const String restoreConfirmTitle = 'Replace all shop data?';
  static String restoreConfirmMessage(String newestSale, int products) =>
      'This backup has $products products and its newest sale is from $newestSale. '
      'All data on this phone will be replaced. A safety copy of the current data is kept.';
  static const String restoreNoSales = 'no sales';
  static const String restoreReplace = 'Replace data';
  static const String restoreDone = 'Backup restored. Sign in again.';
  static const String restoreInProgress = 'Restoring backup. Please wait...';
  static String restoreStalled(String stage) => 'the restore stopped responding while $stage';
  static const String restoreStageReading = 'reading the backup file';
  static const String restoreStageChecking = 'checking the backup';
  static const String restoreStageFlushing = 'saving pending changes';
  static const String restoreStageClosing = 'closing the current data';
  static const String restoreStageSafetyCopy = 'saving a safety copy of the current data';
  static const String restoreStageReplacing = 'replacing the data';
  static const String restoreStageReopening = 'reopening the restored data';
  static const String restoreStageRollingBack = 'putting the previous data back';

  // --- Settings -------------------------------------------------------------
  static const String settingsTitle = 'Settings';
  static const String shopProfile = 'Shop';
  static const String lockTimeoutLabel = 'Lock after';
  static const String biometricLabel = 'Unlock with fingerprint or face';
  static const String biometricUnavailable =
      'No fingerprint or face unlock is set up on this phone.';
  static const String currentPinLabel = 'Current PIN';
  static const String newPinLabel = 'New PIN';
  static const String confirmNewPinLabel = 'Confirm new PIN';
  static const String resetStaffPin = 'Reset Staff PIN';
  static const String signOut = 'Sign out';
  static const String pinChanged = 'PIN changed.';
  static const String staffPinReset = 'Staff PIN reset.';
  static const String securitySection = 'Security';
  static const String accountSection = 'Account';

  // --- Phase 9: PIN recovery, restore PINs, Items Sold, price adjustments ----

  // Security & PINs
  static const String securityAndPins = 'Security & PINs';
  static const String changeOwnerPin = 'Change Owner PIN';
  static const String changeStaffPin = 'Change Staff PIN';
  static const String regenerateRecoveryCode = 'Regenerate Recovery Code';
  static const String generateRecoveryCode = 'Generate Recovery Code';
  static const String actionRegenerateRecoveryCode = 'create a new Recovery Code';

  // Owner Recovery Code
  static const String setupContinue = 'Continue';
  static const String recoveryCodeTitle = 'Owner Recovery Code';
  static const String recoveryCodeIntro =
      'Write this code down and keep it somewhere safe. If you forget the '
      'Owner PIN, this code is the only way to set a new one.';
  static const String recoveryCodeShownOnce = 'This code is shown only once.';
  static const String recoveryCodeSavedCheck = 'I have saved this code';
  static const String recoveryCodeCopy = 'Copy code';
  static const String recoveryCodeCopied = 'Recovery Code copied.';
  static const String recoveryCodeContinue = 'Continue';
  static const String recoveryCodeDone = 'Done';
  static const String recoveryCodeBack = 'Back';
  static const String recoveryCodeRule =
      'The Recovery Code is 12 letters and numbers, like ABCD-EFGH-JKLM.';
  static const String noRecoveryCode =
      'This shop has no Recovery Code. Ask the Owner to sign in and generate one in Settings.';
  static const String incorrectRecoveryCode = 'Incorrect Recovery Code.';
  static const String recoveryPromptTitle = 'Set up PIN recovery';
  static const String recoveryPromptBody =
      'This shop has no Recovery Code yet. Without one, a forgotten Owner PIN '
      'cannot be reset.';
  static const String recoveryCodeReplacedNote =
      'Any earlier Recovery Code no longer works.';

  // Forgot Owner PIN
  static const String forgotOwnerPin = 'Forgot Owner PIN?';
  static const String forgotOwnerPinTitle = 'Reset Owner PIN';
  static const String forgotOwnerPinIntro =
      'Enter the Recovery Code you saved, then choose a new Owner PIN.';
  static const String recoveryCodeLabel = 'Recovery Code';
  static const String resetOwnerPinAction = 'Reset PIN';
  static const String ownerPinResetDone = 'Owner PIN changed. Save your new Recovery Code.';

  // Restore
  static const String restoreKeepPins = "Keep this phone's current Owner & Staff PINs";
  static const String restoreKeepPinsHelp =
      'Turn this off to switch to the Owner and Staff PINs saved inside the backup file.';
  static String backupMissingColumns(String names) => 'it is missing columns ($names)';

  // Items Sold
  static const String salesTabReceipts = 'Receipts';
  static const String salesTabItemsSold = 'Items Sold';
  static const String itemsSoldSearchLabel = 'Search by product name';
  static const String soldPeriodToday = 'Today';
  static const String soldPeriodThisWeek = 'This Week';
  static const String soldPeriodThisMonth = 'This Month';
  static const String soldPeriodAll = 'All';
  static const String noItemsSold = 'No items sold for this search and period.';

  // Price adjustments
  static const String priceAboveZeroRule = 'Enter a price above KES 0.';
  static const String priceAdjustNote =
      'Any price above zero is allowed. The sale keeps the catalog price so the '
      'Owner can review the change.';
  static const String priceAdjusted = 'Price adjusted';
  static String priceAdjustedWas(String catalogPrice) => 'Price adjusted (Was $catalogPrice)';
  static String priceAdjustedAudit(String saleNumber, String product, int was, int now) =>
      '$saleNumber | $product | ${formatKes(was)} -> ${formatKes(now)}';
  static const String priceAdjustmentsSection = 'Price adjustments';
  static const String colProduct = 'Product';
  static const String colQuantity = 'Qty';
  static const String colUnit = 'Unit';
  static const String colSoldPrice = 'Sold price';
  static const String colCatalogPrice = 'Catalog price';
}
