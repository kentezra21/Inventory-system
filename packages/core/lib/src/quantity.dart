/// Formats a stock quantity without trailing zeros, e.g. `12.0` → `12`,
/// `2.50` → `2.5`, `1234` → `1,234`.
String formatQty(double qty) {
  var fixed = qty.toStringAsFixed(3);
  if (fixed.contains('.')) fixed = fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  final negative = fixed.startsWith('-');
  final parts = (negative ? fixed.substring(1) : fixed).split('.');
  final whole = parts[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  final out = parts.length > 1 ? '$whole.${parts[1]}' : whole;
  return negative && out != '0' ? '-$out' : out;
}

/// Parses a user-entered quantity (up to 3 decimals), or null if invalid.
double? parseQty(String input) {
  final s = input.trim().replaceAll(',', '');
  if (!RegExp(r'^-?\d+(\.\d{1,3})?$').hasMatch(s)) return null;
  return double.parse(s);
}
