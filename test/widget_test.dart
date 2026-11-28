import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/app.dart';
import 'package:hardware_pos/core/constants/app_strings.dart';

void main() {
  testWidgets('App builds and shows the app name', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: App()));
    expect(find.text(AppStrings.appName), findsOneWidget);
  });
}
