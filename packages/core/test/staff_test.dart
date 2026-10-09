import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a user without inventory_access (older server) is a till-only employee', () {
    final json = {
      'id': 'u1',
      'email': 'grace@shop.com',
      'name': 'Grace',
      'role': 'cashier',
      'active': true,
      'created_at': '2026-01-01T00:00:00Z',
    };
    final u = User.fromJson(json);
    expect(u.isEmployee, isTrue);
    expect(u.canUseInventory, isFalse);
    expect(u.canEnterStock, isFalse);

    final allowed = User.fromJson({...json, 'inventory_access': true});
    expect(allowed.canUseInventory, isTrue);
    expect(allowed.canEnterStock, isTrue);
    expect(User.fromJson(allowed.toJson()).inventoryAccess, isTrue);

    final clerk = User.fromJson({...json, 'role': 'stock_clerk'});
    expect(clerk.isEmployee, isFalse);
    expect(clerk.canEnterStock, isTrue);
  });

  test('staff api: join codes and Inventory access', () async {
    final demo = DemoBackend(latency: Duration.zero);
    final dio = Dio(BaseOptions(baseUrl: 'http://demo', headers: {'Authorization': 'Bearer demo.manager'}))
      ..httpClientAdapter = demo;
    final api = StaffApi(dio);

    final (code, invite) = await api.invite(inventoryAccess: true);
    expect(code, matches(RegExp(r'^[3-9A-Y]{4}-[3-9A-Y]{4}$')));
    expect(invite.hint, code.substring(5));
    var list = await api.list();
    expect(list.invites.single.inventoryAccess, isTrue);
    expect(list.staff.map((u) => u.role), contains(Role.cashier));

    final grace = await api.update('demo-cashier', inventoryAccess: true);
    expect(grace.inventoryAccess, isTrue);
    await api.cancelInvite(invite.id);
    list = await api.list();
    expect(list.invites, isEmpty);

    final cashier = StaffApi(
      Dio(BaseOptions(baseUrl: 'http://demo', headers: {'Authorization': 'Bearer demo.cashier'}))
        ..httpClientAdapter = demo,
    );
    expect(cashier.list(), throwsA(isA<ApiException>()));
  });
}
