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

  Dio as(DemoBackend demo, String role) =>
      Dio(BaseOptions(baseUrl: 'http://demo', headers: {'Authorization': 'Bearer demo.$role'}))
        ..httpClientAdapter = demo;

  test('staff api: managers reset employees’ passwords, the owner also managers’', () async {
    final demo = DemoBackend(latency: Duration.zero);
    final manager = StaffApi(as(demo, 'manager'));

    await manager.resetPassword('demo-cashier', 'new-password');
    expect(demo.passwordResets, ['demo-cashier']);
    await expectLater(
      manager.resetPassword('demo-manager', 'new-password'),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('your own password'))),
      reason: 'their own password is changed from the account menu',
    );
    await expectLater(
      manager.resetPassword('demo-cashier', 'short'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 400)),
    );
    await StaffApi(as(demo, 'owner')).resetPassword('demo-manager', 'new-password');
    expect(demo.passwordResets, ['demo-cashier', 'demo-manager']);
  });

  test('auth api: an owner resets a forgotten password with a code from NK Flow', () async {
    final api = AuthApi(
      Dio(BaseOptions(baseUrl: 'http://demo'))..httpClientAdapter = DemoBackend(latency: Duration.zero),
    );
    final session = await api.ownerReset(email: 'owner@shop.com', code: 'k7qm 4xpt 9hdw', newPassword: 'new-password');
    expect(session.user.role, Role.owner);
    await expectLater(
      api.ownerReset(email: 'owner@shop.com', code: 'AAAA-AAAA-AAAA', newPassword: 'new-password'),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'invalid_code')),
    );
    await expectLater(
      api.ownerReset(email: 'cashier@shop.com', code: 'K7QM-4XPT-9HDW', newPassword: 'new-password'),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'not_owner')),
    );
  });

  test('auth api: changing your password returns a new session', () async {
    final api = AuthApi(as(DemoBackend(latency: Duration.zero), 'cashier'));
    final session = await api.changePassword(current: 'old-password', newPassword: 'new-password');
    expect(session.user.role, Role.cashier);
    expect(session.refreshToken, isNotEmpty);
    await expectLater(
      api.changePassword(current: 'old-password', newPassword: 'short'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 400)),
    );
  });
}
