import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import 'auth_providers.dart';

/// Shown while the app decides between setup, lock and the main screens.
class SplashScreen extends ConsumerWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final setup = ref.watch(setupCompleteProvider);
    return Scaffold(
      body: Center(
        child: setup.hasError
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(AppStrings.somethingWentWrong),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => ref.invalidate(setupCompleteProvider),
                    child: const Text(AppStrings.retry),
                  ),
                ],
              )
            : const CircularProgressIndicator(),
      ),
    );
  }
}
