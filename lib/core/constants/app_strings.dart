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
      'This file is not a valid backup: $reason.';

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

  // --- Settings -------------------------------------------------------------
  static const String settingsTitle = 'Settings';
  static const String shopProfile = 'Shop';
  static const String lockTimeoutLabel = 'Lock after';
  static const String biometricLabel = 'Unlock with fingerprint or face';
  static const String biometricUnavailable =
      'No fingerprint or face unlock is set up on this phone.';
  static const String changeMyPin = 'Change my PIN';
  static const String currentPinLabel = 'Current PIN';
  static const String newPinLabel = 'New PIN';
  static const String confirmNewPinLabel = 'Confirm new PIN';
  static const String resetStaffPin = 'Reset Staff PIN';
  static const String signOut = 'Sign out';
  static const String pinChanged = 'PIN changed.';
  static const String staffPinReset = 'Staff PIN reset.';
  static const String securitySection = 'Security';
  static const String accountSection = 'Account';
}
