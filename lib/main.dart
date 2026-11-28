import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    // Domain exceptions must surface, not be retried (Riverpod 3 retries by default).
    ProviderScope(retry: (retryCount, error) => null, child: const App()),
  );
}
