import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/theme/app_theme.dart';
import 'package:hardware_pos/shared/widgets/numeric_keypad.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child, {ThemeData? theme, double width = 360, double textScale = 1}) {
  return MaterialApp(
    theme: theme ?? AppTheme.light,
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: Center(child: SizedBox(width: width, child: child)),
      ),
    ),
  );
}

Finder _button(String keyName) => find.descendant(
  of: find.byKey(ValueKey(keyName)),
  matching: find.byType(FilledButton),
);

void main() {
  final digitKeys = [for (var d = 0; d <= 9; d++) 'keypad-$d'];

  testWidgets('digits report their value', (tester) async {
    final pressed = <String>[];
    await tester.pumpWidget(
      _host(NumericKeypad(onDigit: pressed.add, onBackspace: () {})),
    );
    for (var d = 0; d <= 9; d++) {
      await tester.tap(find.byKey(ValueKey('keypad-$d')));
    }
    expect(pressed, ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9']);
  });

  testWidgets('backspace calls onBackspace', (tester) async {
    var count = 0;
    await tester.pumpWidget(
      _host(NumericKeypad(onDigit: (_) {}, onBackspace: () => count++)),
    );
    await tester.tap(find.byKey(const ValueKey('keypad-backspace')));
    expect(count, 1);
  });

  testWidgets('the decimal key is hidden unless onDecimal is given', (tester) async {
    await tester.pumpWidget(
      _host(NumericKeypad(onDigit: (_) {}, onBackspace: () {})),
    );
    expect(find.byKey(const ValueKey('keypad-decimal')), findsNothing);

    var decimals = 0;
    await tester.pumpWidget(
      _host(
        NumericKeypad(
          onDigit: (_) {},
          onBackspace: () {},
          onDecimal: () => decimals++,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('keypad-decimal')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('keypad-decimal')));
    expect(decimals, 1);
  });

  for (final entry in {'light': AppTheme.light, 'dark': AppTheme.dark}.entries) {
    testWidgets('every key is at least 48 dp tall and wide (${entry.key} theme)',
        (tester) async {
      await tester.pumpWidget(
        _host(
          NumericKeypad(onDigit: (_) {}, onBackspace: () {}, onDecimal: () {}),
          theme: entry.value,
        ),
      );
      for (final key in [...digitKeys, 'keypad-decimal', 'keypad-backspace']) {
        final size = tester.getSize(_button(key));
        expect(size.height, greaterThanOrEqualTo(48), reason: '$key height');
        expect(size.width, greaterThanOrEqualTo(48), reason: '$key width');
      }
    });
  }

  testWidgets('keys stay at least 48 dp on a narrow screen', (tester) async {
    await tester.pumpWidget(
      _host(
        NumericKeypad(onDigit: (_) {}, onBackspace: () {}, onDecimal: () {}),
        width: 180,
      ),
    );
    for (final key in [...digitKeys, 'keypad-decimal', 'keypad-backspace']) {
      final size = tester.getSize(_button(key));
      expect(size.width, greaterThanOrEqualTo(48), reason: key);
      expect(size.height, greaterThanOrEqualTo(48), reason: key);
    }
  });

  testWidgets('lays out without overflow at text scale 1.3', (tester) async {
    await tester.pumpWidget(
      _host(
        NumericKeypad(onDigit: (_) {}, onBackspace: () {}, onDecimal: () {}),
        textScale: 1.3,
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_button('keypad-5')).height, greaterThanOrEqualTo(48));
  });

  testWidgets('a key height below 48 dp is rejected', (tester) async {
    expect(
      () => NumericKeypad(onDigit: (_) {}, onBackspace: () {}, keyHeight: 40),
      throwsAssertionError,
    );
  });
}
