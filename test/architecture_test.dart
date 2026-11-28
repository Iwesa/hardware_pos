import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/errors/domain_exceptions.dart';

/// Static audits from Phase 6 (Tasks 6.1 and 6.3) kept as tests so they run
/// on every `flutter test`. Paths are relative to the project root, which is
/// the working directory of `flutter test`.

const _banned = [
  'http',
  'dio',
  'firebase',
  'supabase',
  'hive',
  'provider',
  'bloc',
  'flutter_bloc',
  'riverpod_generator',
  'riverpod_annotation',
  'sqlcipher',
];

List<File> _dartFiles(String root, {bool includeGenerated = false}) => [
  for (final e in Directory(root).listSync(recursive: true))
    if (e is File && e.path.endsWith('.dart') && (includeGenerated || !e.path.endsWith('.g.dart'))) e,
];

/// `path:line: text` for every line in [files] matching [pattern].
List<String> _matches(Iterable<File> files, RegExp pattern) => [
  for (final f in files)
    for (final (i, line) in f.readAsLinesSync().indexed)
      if (pattern.hasMatch(line)) '${f.path}:${i + 1}: ${line.trim()}',
];

void main() {
  group('6.1 packages', () {
    test('pubspec.yaml declares no banned package', () {
      final deps = RegExp(r'^\s{2}([a-z0-9_]+):', multiLine: true)
          .allMatches(File('pubspec.yaml').readAsStringSync())
          .map((m) => m.group(1)!)
          .toSet();
      for (final name in _banned) {
        expect(deps.where((d) => d == name || d.startsWith('${name}_')), isEmpty, reason: name);
      }
      expect(deps, contains('material_ui'));
    });

    test('no source file imports a banned package', () {
      final pattern = RegExp("import 'package:(${_banned.join('|')})[/_a-z]*");
      expect(_matches([..._dartFiles('lib'), ..._dartFiles('test')], pattern), isEmpty);
    });

    test('UI imports material_ui, never the deprecated flutter/material.dart', () {
      final files = [..._dartFiles('lib'), ..._dartFiles('test')];
      expect(_matches(files, RegExp(r"^import 'package:flutter/material\.dart'")), isEmpty);
      expect(_matches(_dartFiles('lib'), RegExp("package:material_ui/material_ui.dart")), isNotEmpty);
    });
  });

  group('6.1 money and quantities', () {
    test('tables have no floating point columns', () {
      expect(_matches(_dartFiles('lib/data/database/tables'), RegExp(r'RealColumn|real\(\)')), isEmpty);
    });

    test('no double is used for a price, amount, balance or quantity', () {
      final pattern = RegExp(
        r'\bdouble\b\??\s+\w*(price|amount|kes|total|balance|paid|deposit|qty|quantity|stock|cost)',
        caseSensitive: false,
      );
      expect(_matches(_dartFiles('lib'), pattern), isEmpty);
      expect(_matches(_dartFiles('lib'), RegExp(r'toDouble\(|double\.parse|double\.tryParse')), isEmpty);
    });
  });

  group('6.1 layering', () {
    test('widgets and providers never call DAO write methods', () {
      final ui = [..._dartFiles('lib/features'), ..._dartFiles('lib/shared'), File('lib/app.dart')];
      final writes = RegExp(
        r'Dao\.(insert\w*|update\w*|put|link\w*|apply\w*|guarded\w*|release\w*)\(|'
        r'customStatement\(|customUpdate\(|\.into\(|\.batch\(',
      );
      expect(_matches(ui, writes), isEmpty);
    });
  });

  group('6.3 privacy', () {
    test('lib/ has no print, debugPrint or developer.log calls', () {
      expect(
        _matches(_dartFiles('lib'), RegExp(r'(^|[^\w.])print\(|debugPrint\(|developer\.log\(|dart:developer')),
        isEmpty,
      );
    });

    test('M-Pesa codes are masked in exception text', () {
      const code = 'SK12AB34CD';
      expect(const DuplicateMpesaCodeException(code).toString(), isNot(contains(code)));
      expect(const DuplicateMpesaCodeException(code).toString(), contains('********CD'));
      expect(const InvalidMpesaCodeException(code).toString(), isNot(contains(code)));
      expect(maskMpesaCode('AB'), '**');
      expect(maskMpesaCode(''), '');
    });
  });
}
