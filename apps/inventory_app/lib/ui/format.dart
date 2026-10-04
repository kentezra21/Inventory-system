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
