import 'package:flutter_test/flutter_test.dart';
import 'package:hardware_pos/core/utils/csv_writer.dart';

void main() {
  test('plain cells are unchanged', () {
    expect(CsvWriter.row(['Cement', 'bag']), 'Cement,bag');
  });

  test('integers are written as-is, including negatives', () {
    expect(CsvWriter.row([1250, -500, 0]), '1250,-500,0');
  });

  test('null becomes an empty cell', () {
    expect(CsvWriter.row(['a', null, 'b']), 'a,,b');
  });

  test('commas, quotes and newlines are quoted per RFC 4180', () {
    expect(CsvWriter.cell('Nails, 3 inch'), '"Nails, 3 inch"');
    expect(CsvWriter.cell('5" pipe'), '"5"" pipe"');
    expect(CsvWriter.cell('line1\nline2'), '"line1\nline2"');
  });

  test('formula-like text is neutralized with a leading quote', () {
    expect(CsvWriter.cell('=SUM(A1:A9)'), "'=SUM(A1:A9)");
    expect(CsvWriter.cell('+254712345678'), "'+254712345678");
    expect(CsvWriter.cell('-cmd'), "'-cmd");
    expect(CsvWriter.cell('@import'), "'@import");
  });

  test('neutralized text that also needs quoting is quoted', () {
    expect(CsvWriter.cell('=A1,B1'), '"\'=A1,B1"');
  });

  test('text with a formula character not at the start is untouched', () {
    expect(CsvWriter.cell('a=b'), 'a=b');
  });

  test('table joins rows with CRLF and ends with a line break', () {
    expect(
      CsvWriter.table([
        ['Item', 'Total'],
        ['Cement', 750],
      ]),
      'Item,Total\r\nCement,750\r\n',
    );
  });
}
