import 'package:dio/dio.dart';

import '../models/user.dart';
import 'api_exception.dart';

/// A join code waiting to be used. The code itself is only shown once, when
/// it's made; afterwards the last group ([hint]) tells codes apart.
class StaffInvite {
  const StaffInvite({
    required this.id,
    required this.hint,
    this.role = Role.cashier,
    required this.inventoryAccess,
    required this.createdBy,
    required this.expiresAt,
  });

  factory StaffInvite.fromJson(Map<String, dynamic> j) => StaffInvite(
    id: j['id'] as String,
    hint: j['hint'] as String,
    role: j['role'] == 'manager' ? Role.manager : Role.cashier,
    inventoryAccess: j['inventory_access'] as bool? ?? false,
    createdBy: j['created_by'] as String? ?? '',
    expiresAt: DateTime.parse(j['expires_at'] as String).toLocal(),
  );

  final String id;
  final String hint;

  /// The account the code makes: an employee ([Role.cashier]) or a manager.
  final Role role;
  final bool inventoryAccess;
  final String createdBy;
  final DateTime expiresAt;
}

/// Everyone with an account, and the join codes not used yet.
class StaffList {
  const StaffList({required this.staff, required this.invites});

  factory StaffList.fromJson(Map<String, dynamic> j) => StaffList(
    staff: [for (final u in j['staff'] as List? ?? const []) User.fromJson(u as Map<String, dynamic>)],
    invites: [for (final i in j['invites'] as List? ?? const []) StaffInvite.fromJson(i as Map<String, dynamic>)],
  );

  final List<User> staff;
  final List<StaffInvite> invites;
}

/// Managing employees (owners, admins and managers only).
class StaffApi {
  const StaffApi(this._dio);

  final Dio _dio;

  Future<StaffList> list() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/staff');
    return StaffList.fromJson(res.data!);
  });

  /// A new join code for one employee, or (made by the owner) a manager.
  /// Returns the code (shown only now).
  Future<(String, StaffInvite)> invite({Role role = Role.cashier, bool inventoryAccess = false}) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/staff/invites',
      data: {'role': role == Role.manager ? 'manager' : 'cashier', 'inventory_access': inventoryAccess},
    );
    return (res.data!['code'] as String, StaffInvite.fromJson(res.data!['invite'] as Map<String, dynamic>));
  });

  Future<void> cancelInvite(String id) => _call(() => _dio.delete<void>('/staff/invites/$id'));

  /// Turns an employee's Inventory access or scanning on or off, or disables (enables)
  /// someone. Managers can only be changed by the owner.
  Future<User> update(String id, {bool? inventoryAccess, bool? active, bool? canScan}) => _call(() async {
    final res = await _dio.patch<Map<String, dynamic>>(
      '/staff/$id',
      data: {'inventory_access': ?inventoryAccess, 'active': ?active, 'can_scan': ?canScan},
    );
    return User.fromJson(res.data!);
  });

  /// Gives someone who forgot their password a new one, and signs them out
  /// everywhere. Managers' passwords can only be reset by the owner.
  Future<void> resetPassword(String id, String newPassword) =>
      _call(() => _dio.post<void>('/staff/$id/password', data: {'new_password': newPassword}));

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
