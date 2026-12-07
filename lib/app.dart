import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/constants/app_strings.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/auth_providers.dart';
import 'features/auth/lock_screen.dart';
import 'features/auth/session.dart';
import 'features/auth/setup_screen.dart';
import 'features/auth/splash_screen.dart';
import 'features/customers/customer_detail_screen.dart';
import 'features/customers/customers_screen.dart';
import 'features/customers/settle_debt_screen.dart';
import 'features/dashboard/dashboard_providers.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'features/expenses/expenses_screen.dart';
import 'features/inventory/inventory_screen.dart';
import 'features/inventory/movement_history_screen.dart';
import 'features/inventory/product_detail_screen.dart';
import 'features/inventory/product_form_screen.dart';
import 'features/pos/cart_screen.dart';
import 'features/pos/checkout_screen.dart';
import 'features/pos/pos_screen.dart';
import 'features/reservations/new_reservation_screen.dart';
import 'features/reservations/reservation_detail_screen.dart';
import 'features/reservations/reservation_providers.dart';
import 'features/reservations/reservations_screen.dart';
import 'features/sales/sale_detail_screen.dart';
import 'features/sales/sales_list_screen.dart';
import 'features/reports/reports_screen.dart';
import 'features/settings/backup_providers.dart';
import 'features/settings/restoring_screen.dart';
import 'features/settings/settings_screen.dart';
import 'shared/widgets/app_shell.dart';

abstract final class Routes {
  static const splash = '/splash';
  static const setup = '/setup';
  static const lock = '/lock';
  static const dashboard = '/dashboard';
  static const pos = '/pos';
  static const sales = '/sales';
  static const reservations = '/reservations';
  static const customers = '/customers';
  static const inventory = '/inventory';
  static const settings = '/settings';
  static const reports = '/reports';
  static const expenses = '/expenses';
  static const restoring = '/restoring';

  /// Owner only (R17.9, A5). Staff are sent to the dashboard.
  static const ownerOnly = [reports];
}

/// Decides where a user may be, from setup and session state (R1.1, R1.4).
String? appRedirect({
  required bool? setupComplete,
  required SessionState session,
  required String location,
  bool restoring = false,
}) {
  // A restore is replacing the database file: nothing but the static
  // restoring screen may be shown, so no screen reads the database.
  if (restoring) {
    return location == Routes.restoring ? null : Routes.restoring;
  }
  // Setup state not known yet.
  if (setupComplete == null) {
    return location == Routes.splash ? null : Routes.splash;
  }
  if (!setupComplete) {
    return location == Routes.setup ? null : Routes.setup;
  }
  if (!session.isActive) {
    return location == Routes.lock ? null : Routes.lock;
  }
  if (!session.isOwner && Routes.ownerOnly.any(location.startsWith)) {
    return Routes.dashboard;
  }
  const entryScreens = {Routes.setup, Routes.lock, Routes.splash, Routes.restoring};
  return entryScreens.contains(location) ? Routes.dashboard : null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(sessionProvider, (_, _) => refresh.value++);
  ref.listen(setupCompleteProvider, (_, _) => refresh.value++);
  ref.listen(isRestoringDatabaseProvider, (_, _) => refresh.value++);

  final router = GoRouter(
    initialLocation: Routes.splash,
    refreshListenable: refresh,
    redirect: (context, state) => appRedirect(
      restoring: ref.read(isRestoringDatabaseProvider),
      setupComplete: ref.read(setupCompleteProvider).value,
      session: ref.read(sessionProvider),
      location: state.matchedLocation,
    ),
    routes: [
      GoRoute(path: Routes.splash, builder: (_, _) => const SplashScreen()),
      GoRoute(path: Routes.setup, builder: (_, _) => const SetupScreen()),
      GoRoute(path: Routes.lock, builder: (_, _) => const LockScreen()),
      GoRoute(path: Routes.restoring, builder: (_, _) => const RestoringScreen()),
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: Routes.dashboard,
            builder: (_, _) => const DashboardScreen(),
          ),
          GoRoute(
            path: Routes.pos,
            builder: (_, _) => const PosScreen(),
            routes: [
              GoRoute(path: 'cart', builder: (_, _) => const CartScreen()),
              GoRoute(path: 'checkout', builder: (_, _) => const CheckoutScreen()),
            ],
          ),
          GoRoute(
            path: Routes.sales,
            builder: (_, _) => const SalesListScreen(),
            routes: [
              GoRoute(
                path: ':id',
                builder: (_, state) => SaleDetailScreen(
                  saleId: int.parse(state.pathParameters['id']!),
                ),
              ),
            ],
          ),
          GoRoute(
            path: Routes.reservations,
            builder: (_, _) => const ReservationsScreen(),
            routes: [
              GoRoute(path: 'new', builder: (_, _) => const NewReservationScreen()),
              GoRoute(
                path: ':id',
                builder: (_, state) => ReservationDetailScreen(
                  reservationId: int.parse(state.pathParameters['id']!),
                ),
              ),
            ],
          ),
          GoRoute(
            path: Routes.customers,
            builder: (_, _) => const CustomersScreen(),
            routes: [
              GoRoute(
                path: ':id',
                builder: (_, state) => CustomerDetailScreen(
                  customerId: int.parse(state.pathParameters['id']!),
                ),
                routes: [
                  GoRoute(
                    path: 'settle',
                    builder: (_, state) => SettleDebtScreen(
                      customerId: int.parse(state.pathParameters['id']!),
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: Routes.inventory,
            builder: (_, _) => const InventoryScreen(),
            routes: [
              // `new` is declared before `:id` so it is not read as an id.
              GoRoute(
                path: 'new',
                builder: (_, _) => const ProductFormScreen(),
              ),
              GoRoute(
                path: ':id',
                builder: (_, state) => ProductDetailScreen(
                  productId: int.parse(state.pathParameters['id']!),
                ),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (_, state) => ProductFormScreen(
                      productId: int.parse(state.pathParameters['id']!),
                    ),
                  ),
                  GoRoute(
                    path: 'movements',
                    builder: (_, state) => MovementHistoryScreen(
                      productId: int.parse(state.pathParameters['id']!),
                    ),
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            path: Routes.settings,
            builder: (_, _) => const SettingsScreen(),
          ),
          GoRoute(
            path: Routes.expenses,
            builder: (_, _) => const ExpensesScreen(),
          ),
          GoRoute(
            path: Routes.reports,
            builder: (_, _) => const ReportsScreen(),
          ),
        ],
      ),
    ],
  );

  ref.onDispose(() {
    router.dispose();
    refresh.dispose();
  });
  return router;
});

/// Root widget: theme, routing and idle lock.
class App extends ConsumerStatefulWidget {
  const App({super.key});

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Expire overdue holds on launch (R13.2).
      ref.read(holdExpiryProvider)();
      // Remove temporary backups and shared PDFs older than a day (R19.6).
      ref.read(backupServiceProvider).cleanupStaleBackups().catchError((_) => 0);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // While a restore swaps the database file, nothing may touch it.
    if (ref.read(isRestoringDatabaseProvider)) return;
    ref.read(sessionProvider.notifier).onLifecycleChanged(state);
    if (state == AppLifecycleState.resumed) {
      // And on every resume.
      ref.read(holdExpiryProvider)();
      // The EAT day may have changed while the app was in the background.
      ref.read(todayRangeProvider.notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: AppStrings.appName,
      debugShowCheckedModeBanner: kDebugMode,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      routerConfig: ref.watch(routerProvider),
    );
  }
}
