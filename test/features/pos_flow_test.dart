import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/app.dart';
import 'package:hardware_pos/core/constants/app_strings.dart';
import 'package:hardware_pos/core/constants/domain_enums.dart';
import 'package:hardware_pos/core/constants/roles.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/utils/pin_hasher.dart';
import 'package:hardware_pos/core/utils/stock_qty.dart';
import 'package:hardware_pos/data/database/app_database.dart';
import 'package:hardware_pos/data/database/daos/settings_dao.dart';
import 'package:hardware_pos/data/providers.dart';
import 'package:hardware_pos/data/services/share_service.dart';
import 'package:hardware_pos/features/auth/auth_providers.dart';
import 'package:hardware_pos/features/auth/biometric_gateway.dart';
import 'package:hardware_pos/features/pos/pos_providers.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_db.dart';

class _NoBiometrics implements BiometricGateway {
  @override
  Future<bool> authenticate() async => false;

  @override
  Future<bool> isAvailable() async => false;
}

class _RecordingShare implements ShareService {
  final texts = <String>[];
  final files = <String>[];

  @override
  Future<void> shareText(String text, {String? subject}) async => texts.add(text);

  @override
  Future<void> shareFile(bytes, String fileName, {required String mimeType}) async =>
      files.add(fileName);

  @override
  Future<void> shareFiles(List<String> paths, {required String mimeType}) async =>
      files.addAll(paths);
}

final PinHasher _fastHasher = PinHasher(iterations: 50);

/// Drives POS screens on an in-memory database. Database calls go through
/// [real] because Drift's native connection only progresses in real async.
class _Pos {
  _Pos(this.tester);

  final WidgetTester tester;
  late final AppDatabase db;
  final share = _RecordingShare();
  late int cementId;

  Future<T> real<T>(Future<T> Function() body) async => (await tester.runAsync(body)) as T;

  Future<void> start() async {
    db = await real(createTestDb);
    await real(() async {
      for (final (role, pin) in [(Role.owner, '1234'), (Role.staff, '5678')]) {
        await db.authDao.insertUser(
          ShopUsersCompanion.insert(
            role: role,
            displayName: role.label,
            pinHash: _fastHasher.hash(pin),
            failedAttempts: 0,
            lockoutLevel: 0,
            createdAt: testNow,
          ),
        );
      }
      await db.settingsDao.put(SettingKeys.shopName, 'Mwangi Hardware');
      await db.settingsDao.put(SettingKeys.setupComplete, '1');
      cementId = await db.productDao.insertProduct(
        ProductsCompanion.insert(
          name: 'Cement 50kg',
          unit: UnitOfMeasure.bag,
          costPrice: 600,
          sellingPrice: 750,
          currentStock: StockQty.tryParse('10')!,
          reservedStock: StockQty.zero,
          minStockLevel: StockQty.zero,
          isActive: const Value(true),
        ),
      );
    });
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      var closed = false;
      db.close().whenComplete(() => closed = true);
      for (var i = 0; i < 100 && !closed; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          // Fixed date: the expected sale numbers are S-20261128-NNNN.
          clockProvider.overrideWithValue(testClock()),
          pinHasherProvider.overrideWithValue(_fastHasher),
          biometricGatewayProvider.overrideWithValue(_NoBiometrics()),
          shareServiceProvider.overrideWithValue(share),
        ],
        child: const App(),
      ),
    );
    await settle();
    await tap(find.byKey(const ValueKey('profile-staff')));
    await typePin('5678');
  }

  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 350));
    }
  }

  Future<void> tap(Finder finder) async {
    for (final m in tester.stateList<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))) {
      m.removeCurrentSnackBar();
    }
    await tester.pump();
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle();
  }

  Future<void> typePin(String digits) async {
    for (final d in digits.split('')) {
      await tester.tap(find.byKey(ValueKey('keypad-$d')));
      await tester.pump();
    }
    await tap(find.byKey(const ValueKey('pin-submit')));
  }

  Future<void> enter(Finder field, String text) async {
    await tester.ensureVisible(field);
    await tester.enterText(field, text);
    await tester.pump();
  }

  String textOf(Key key) => tester.widget<Text>(find.byKey(key)).data!;
}

void main() {
  testWidgets('cash sale with change: one line per product, applied cash stored, receipt shared',
      (tester) async {
    final pos = _Pos(tester);
    await pos.start();

    await pos.tap(find.text(AppStrings.navSell));
    final tile = find.byKey(ValueKey('pos-product-${pos.cementId}'));
    await pos.tap(tile);
    await pos.tap(tile); // same product again: one line, quantity 2
    await pos.tap(find.byKey(const ValueKey('view-cart')));

    expect(find.byKey(ValueKey('cart-line-${pos.cementId}')), findsOneWidget);
    expect(pos.textOf(const ValueKey('cart-total')), 'KES 1,500');

    await pos.tap(find.byKey(const ValueKey('go-checkout')));
    expect(pos.textOf(const ValueKey('checkout-total')), 'KES 1,500');

    await pos.enter(find.byKey(const ValueKey('cash-tendered')), '2000');
    expect(pos.textOf(const ValueKey('change-due')), 'KES 500');
    expect(pos.textOf(const ValueKey('checkout-paid')), 'KES 1,500');
    expect(pos.textOf(const ValueKey('checkout-balance')), 'KES 0');

    await pos.tap(find.byKey(const ValueKey('complete-sale')));
    await pos.settle();

    // Receipt screen.
    expect(find.byKey(const ValueKey('receipt-text')), findsOneWidget);
    expect(find.textContaining('Receipt S-20261128-0001', findRichText: true), findsWidgets);

    final sale = (await pos.real(() => pos.db.select(pos.db.sales).get())).single;
    expect(sale.status, SaleStatus.completed);
    expect(sale.amountPaid, 1500);
    final payment = (await pos.real(() => pos.db.paymentDao.paymentsForSale(sale.id))).single;
    expect(payment.method, PaymentMethod.cash);
    expect(payment.amount, 1500, reason: 'change is not stored');
    final items = await pos.real(() => pos.db.saleDao.itemsForSale(sale.id));
    expect(items.single.quantity.format(), '2');
    final cement = await pos.real(() => pos.db.productDao.byId(pos.cementId));
    expect(cement!.currentStock.format(), '8');

    await pos.tap(find.byKey(const ValueKey('share-text')));
    expect(pos.share.texts.single, contains('Receipt S-20261128-0001'));
    await pos.tap(find.byKey(const ValueKey('share-pdf')));
    expect(pos.share.files.single, 'receipt_S-20261128-0001.pdf');
  });

  testWidgets('a balance needs a customer before the sale can complete', (tester) async {
    final pos = _Pos(tester);
    await pos.start();

    await pos.tap(find.text(AppStrings.navSell));
    await pos.tap(find.byKey(ValueKey('pos-product-${pos.cementId}')));
    await pos.tap(find.byKey(const ValueKey('view-cart')));
    await pos.tap(find.byKey(const ValueKey('go-checkout')));

    await pos.enter(find.byKey(const ValueKey('cash-tendered')), '500');
    expect(pos.textOf(const ValueKey('checkout-balance')), 'KES 250');
    expect(find.text(AppStrings.creditNeedsCustomer), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey('complete-sale'))).onPressed,
      isNull,
    );

    // Add a new customer from the picker.
    await pos.tap(find.byKey(const ValueKey('checkout-customer')));
    await pos.tap(find.byKey(const ValueKey('new-customer')));
    await pos.enter(find.byKey(const ValueKey('customer-name')), 'Wanjiru');
    await pos.enter(find.byKey(const ValueKey('customer-phone')), '0712 345 678');
    await pos.tap(find.byKey(const ValueKey('customer-save')));
    await pos.settle();

    expect(find.text('Wanjiru'), findsOneWidget);
    expect(find.text(AppStrings.creditNeedsCustomer), findsNothing);
    await pos.tap(find.byKey(const ValueKey('complete-sale')));
    await pos.settle();

    final sale = (await pos.real(() => pos.db.select(pos.db.sales).get())).single;
    expect(sale.status, SaleStatus.partial);
    expect(sale.balance, 250);
    final customer = (await pos.real(() => pos.db.select(pos.db.customers).get())).single;
    expect(customer.phone, '+254712345678');
    expect(sale.customerId, customer.id);
  });

  testWidgets('M-Pesa above the total blocks checkout with a message', (tester) async {
    final pos = _Pos(tester);
    await pos.start();

    await pos.tap(find.text(AppStrings.navSell));
    await pos.tap(find.byKey(ValueKey('pos-product-${pos.cementId}')));
    await pos.tap(find.byKey(const ValueKey('view-cart')));
    await pos.tap(find.byKey(const ValueKey('go-checkout')));
    await pos.tap(find.byKey(const ValueKey('add-mpesa')));
    await pos.enter(find.byKey(const ValueKey('mpesa-amount-0')), '800');
    expect(find.text(AppStrings.mpesaExceedsTotal('KES 750')), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey('complete-sale'))).onPressed,
      isNull,
    );
  });
}
