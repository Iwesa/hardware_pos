import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = await getApplicationDocumentsDirectory();
  final databasePath =
      '${directory.path}${Platform.pathSeparator}hardware_pos.sqlite';
  runApp(
    ProviderScope(
      // Domain exceptions must surface, not be retried (Riverpod 3 retries by default).
      retry: (retryCount, error) => null,
      overrides: [databasePathProvider.overrideWithValue(databasePath)],
      child: const App(),
    ),
  );
}
