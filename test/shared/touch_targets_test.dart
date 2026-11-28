import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/constants/units.dart';
import 'package:hardware_pos/core/theme/app_theme.dart';
import 'package:hardware_pos/core/theme/status_colors.dart';
import 'package:hardware_pos/shared/widgets/kes_widgets.dart';
import 'package:hardware_pos/shared/widgets/pin_pad.dart';
import 'package:hardware_pos/shared/widgets/qty_field.dart';
import 'package:material_ui/material_ui.dart';

const double _min = 48;

/// Asserts every interactive control currently on screen is at least 48 dp.
/// Bare Switch and Checkbox are not checked: the app only uses SwitchListTile,
/// whose whole row is the touch target.
void expectMinTouchTargets(WidgetTester tester) {
  final interactive = find.byWidgetPredicate(
    (w) =>
        w is ButtonStyleButton ||
        w is IconButton ||
        w is FloatingActionButton ||
        w is ListTile,
  );
  expect(interactive, findsWidgets);
  for (final element in interactive.evaluate()) {
    final size = tester.getSize(find.byElementPredicate((e) => e == element));
    expect(
      size.height,
      greaterThanOrEqualTo(_min),
      reason: '${element.widget.runtimeType} height',
    );
    expect(
      size.width,
      greaterThanOrEqualTo(_min),
      reason: '${element.widget.runtimeType} width',
    );
  }
}

Widget _host(Widget child, ThemeData theme) => MaterialApp(
  theme: theme,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  final themes = {'light': AppTheme.light, 'dark': AppTheme.dark};

  for (final entry in themes.entries) {
    group('${entry.key} theme', () {
      testWidgets('buttons, icon buttons, switches and tiles are at least 48 dp',
          (tester) async {
        await tester.pumpWidget(
          _host(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FilledButton(onPressed: () {}, child: const Text('A')),
                FilledButton.tonal(onPressed: () {}, child: const Text('B')),
                ElevatedButton(onPressed: () {}, child: const Text('C')),
                OutlinedButton(onPressed: () {}, child: const Text('D')),
                TextButton(onPressed: () {}, child: const Text('E')),
                IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
                const ListTile(title: Text('Row')),
                SwitchListTile(value: false, onChanged: (_) {}, title: const Text('S')),
              ],
            ),
            entry.value,
          ),
        );
        expectMinTouchTargets(tester);
      });

      testWidgets('PIN pad controls are at least 48 dp, including a disabled submit',
          (tester) async {
        await tester.pumpWidget(
          _host(
            SizedBox(
              width: 320,
              child: PinPad(submitLabel: 'Unlock', onSubmit: (_) async => null),
            ),
            entry.value,
          ),
        );
        expectMinTouchTargets(tester);
      });
    });
  }

  test('both themes use Material 3, padded tap targets and status colors', () {
    for (final theme in themes.values) {
      expect(theme.useMaterial3, isTrue);
      expect(theme.materialTapTargetSize, MaterialTapTargetSize.padded);
      expect(theme.extension<StatusColors>(), isNotNull);
    }
    expect(AppTheme.light.brightness, Brightness.light);
    expect(AppTheme.dark.brightness, Brightness.dark);
    expect(AppTheme.minTouchTarget, 48);
  });

  group('PinPad', () {
    testWidgets('submit is disabled until 4 digits are entered', (tester) async {
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 320,
            child: PinPad(submitLabel: 'Go', onSubmit: (_) async => null),
          ),
          AppTheme.light,
        ),
      );
      FilledButton submit() =>
          tester.widget<FilledButton>(find.byKey(const ValueKey('pin-submit')));
      expect(submit().onPressed, isNull);
      for (final d in ['1', '2', '3']) {
        await tester.tap(find.byKey(ValueKey('keypad-$d')));
      }
      await tester.pump();
      expect(submit().onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('keypad-4')));
      await tester.pump();
      expect(submit().onPressed, isNotNull);
    });

    testWidgets('submits the entered PIN and accepts at most 6 digits', (tester) async {
      String? received;
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 320,
            child: PinPad(
              submitLabel: 'Go',
              onSubmit: (pin) async {
                received = pin;
                return null;
              },
            ),
          ),
          AppTheme.light,
        ),
      );
      for (final d in ['1', '2', '3', '4', '5', '6', '7', '8']) {
        await tester.tap(find.byKey(ValueKey('keypad-$d')));
      }
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pin-submit')));
      await tester.pump();
      expect(received, '123456');
    });

    testWidgets('shows the error and clears the PIN after a failed attempt',
        (tester) async {
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 320,
            child: PinPad(submitLabel: 'Go', onSubmit: (_) async => 'Incorrect PIN.'),
          ),
          AppTheme.light,
        ),
      );
      for (final d in ['1', '2', '3', '4']) {
        await tester.tap(find.byKey(ValueKey('keypad-$d')));
      }
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pin-submit')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Incorrect PIN.'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(const ValueKey('pin-submit'))).onPressed,
        isNull,
      );

      // Typing again clears the message.
      await tester.tap(find.byKey(const ValueKey('keypad-1')));
      await tester.pump();
      expect(find.text('Incorrect PIN.'), findsNothing);
    });

    testWidgets('backspace removes the last digit', (tester) async {
      await tester.pumpWidget(
        _host(
          SizedBox(
            width: 320,
            child: PinPad(submitLabel: 'Go', onSubmit: (_) async => null),
          ),
          AppTheme.light,
        ),
      );
      for (final d in ['1', '2', '3', '4']) {
        await tester.tap(find.byKey(ValueKey('keypad-$d')));
      }
      await tester.tap(find.byKey(const ValueKey('keypad-backspace')));
      await tester.pump();
      expect(
        tester.widget<FilledButton>(find.byKey(const ValueKey('pin-submit'))).onPressed,
        isNull,
      );
    });
  });

  group('QtyField and KesField validation', () {
    test('QtyField.validate follows the unit', () {
      expect(QtyField.validate('2.5', UnitOfMeasure.kg), isNull);
      expect(QtyField.validate('0.25', UnitOfMeasure.bag), isNull);
      expect(QtyField.validate('2.5', UnitOfMeasure.pcs), isNotNull);
      expect(QtyField.validate('3', UnitOfMeasure.pcs), isNull);
      expect(QtyField.validate('0.2505', UnitOfMeasure.kg), isNotNull);
      expect(QtyField.validate('', UnitOfMeasure.kg), isNotNull);
      expect(QtyField.validate('0', UnitOfMeasure.kg), isNotNull);
      expect(QtyField.validate('0', UnitOfMeasure.kg, allowZero: true), isNull);
    });

    test('KesField.parse accepts whole shillings only', () {
      expect(KesField.parse('1,250'), 1250);
      expect(KesField.parse('0'), 0);
      expect(KesField.parse('0', allowZero: false), isNull);
      expect(KesField.parse('12.5'), isNull);
      expect(KesField.parse(''), isNull);
    });

    testWidgets('QtyField hides decimals for whole-only units', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(QtyField(controller: controller, unit: UnitOfMeasure.pcs), AppTheme.light),
      );
      await tester.enterText(find.byType(TextFormField), '2.5');
      expect(controller.text, '25');

      await tester.pumpWidget(
        _host(QtyField(controller: controller, unit: UnitOfMeasure.kg), AppTheme.light),
      );
      await tester.enterText(find.byType(TextFormField), '2.5');
      expect(controller.text, '2.5');
    });
  });
}
