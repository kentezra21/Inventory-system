import 'package:core/core.dart';

/// Gross margin as a fraction of price, or null when the price is zero.
double? marginOf(Product p) => p.priceCents == 0 ? null : (p.priceCents - p.costCents) / p.priceCents;

String percent(double? v) => v == null ? '—' : '${(v * 100).toStringAsFixed(v.abs() < 0.1 ? 1 : 0)}%';

String taxLabel(int bp) => '${(bp / 100).toStringAsFixed(bp % 100 == 0 ? 0 : 2)}%';

extension RoleLabel on Role {
  String get label => switch (this) {
    Role.owner => 'Owner',
    Role.admin => 'Admin',
    Role.manager => 'Manager',
    Role.stockClerk => 'Stock clerk',
    Role.cashier => 'Cashier',
  };
}

/// Up to two initials from a display name, e.g. "Amina (Manager)" → "AM".
String initials(String name) {
  final words = name.replaceAll(RegExp(r'[^A-Za-z ]'), ' ').split(' ').where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return '?';
  return words.take(2).map((w) => w[0].toUpperCase()).join();
}
