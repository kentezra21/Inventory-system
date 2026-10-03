/// Formats minor units as a decimal amount, e.g. `12345` → `123.45`.
String formatCents(int cents, {String symbol = ''}) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  final whole = (abs ~/ 100).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  final frac = (abs % 100).toString().padLeft(2, '0');
  return '$sign$symbol$whole.$frac';
}

/// Parses a user-entered amount like `"1,234.5"` into cents, or null if invalid.
int? parseCents(String input) {
  final s = input.trim().replaceAll(',', '');
  final match = RegExp(r'^(\d+)(?:\.(\d{0,2}))?$').firstMatch(s);
  if (match == null) return null;
  final whole = int.parse(match.group(1)!);
  final frac = (match.group(2) ?? '').padRight(2, '0');
  return whole * 100 + int.parse(frac);
}
