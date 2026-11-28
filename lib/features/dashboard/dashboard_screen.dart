import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../auth/auth_providers.dart';
import '../auth/session.dart';

/// Placeholder until the live tiles arrive in Phase 5.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user;
    final shop = ref.watch(shopNameProvider).value ?? AppStrings.appName;
    return Scaffold(
      appBar: AppBar(
        title: Text(shop),
        actions: [
          IconButton(
            key: const ValueKey('open-settings'),
            tooltip: AppStrings.openSettings,
            icon: const Icon(Icons.settings),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.welcome(user?.displayName ?? ''),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(AppStrings.dashboardComingSoon),
          ],
        ),
      ),
    );
  }
}
