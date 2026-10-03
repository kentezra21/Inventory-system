import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_app/router.dart';

void main() {
  test('owners and managers land on the dashboard, others on scanning', () {
    expect(homeFor(Role.owner), '/dashboard');
    expect(homeFor(Role.manager), '/dashboard');
    expect(homeFor(Role.stockClerk), '/scan');
    expect(homeFor(Role.cashier), '/scan');
    expect(homeFor(null), '/scan');
  });
}
