/// RFC 4180 CSV output with spreadsheet formula neutralization (R17.6).
abstract final class CsvWriter {
  static const String lineBreak = '\r\n';

  /// Encodes one cell. [int] values are written as-is. Everything else is
  /// converted with `toString()`, neutralized and quoted when needed.
  /// `null` becomes an empty cell.
  static String cell(Object? value) {
    if (value == null) return '';
    if (value is int) return value.toString();
    return _quoteIfNeeded(_neutralize(value.toString()));
  }

  static String row(Iterable<Object?> cells) => cells.map(cell).join(',');

  static String table(Iterable<Iterable<Object?>> rows) =>
      rows.map(row).join(lineBreak) + lineBreak;

  /// Prefixes a single quote to text a spreadsheet could run as a formula.
  static String _neutralize(String text) {
    if (text.isEmpty) return text;
    const risky = {'=', '+', '-', '@', '\t', '\r'};
    return risky.contains(text[0]) ? "'$text" : text;
  }

  static String _quoteIfNeeded(String text) {
    final needsQuotes =
        text.contains(',') ||
        text.contains('"') ||
        text.contains('\n') ||
        text.contains('\r') ||
        text.startsWith(' ') ||
        text.endsWith(' ');
    if (!needsQuotes) return text;
    return '"${text.replaceAll('"', '""')}"';
  }
}
