import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'core/constants/app_strings.dart';

/// Root widget. Routing, theming and session handling arrive in Phase 2.
class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppStrings.appName,
      debugShowCheckedModeBanner: kDebugMode,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      home: const Scaffold(
        body: Center(child: Text(AppStrings.appName)),
      ),
    );
  }
}
