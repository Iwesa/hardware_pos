import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';

/// Bottom navigation around the main sections.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  static const _destinations = [
    (path: '/dashboard', icon: Icons.dashboard, label: AppStrings.navDashboard),
    (path: '/pos', icon: Icons.point_of_sale, label: AppStrings.navSell),
    (path: '/reservations', icon: Icons.inventory, label: AppStrings.navHolds),
    (path: '/customers', icon: Icons.people, label: AppStrings.navCustomers),
    (path: '/inventory', icon: Icons.inventory_2, label: AppStrings.navInventory),

  ];

  int get _selectedIndex {
    final index = _destinations.indexWhere((d) => location.startsWith(d.path));
    return index < 0 ? 0 : index;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (i) => context.go(_destinations[i].path),
        destinations: [
          for (final d in _destinations)
            NavigationDestination(icon: Icon(d.icon), label: d.label),
        ],
      ),
    );
  }
}
