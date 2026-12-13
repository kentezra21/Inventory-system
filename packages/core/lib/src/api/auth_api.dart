import 'package:dio/dio.dart';

import '../models/auth_session.dart';
import '../models/user.dart';
import 'api_exception.dart';

class AuthApi {
  const AuthApi(this._dio);

  final Dio _dio;

  Future<AuthSession> login(String email, String password) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/auth/login',
        data: {'email': email.trim(), 'password': password},
      );
      return AuthSession.fromJson(res.data!);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// An employee creates their account with a join code from a manager.
  Future<AuthSession> join({
    required String code,
    required String name,
    required String email,
    required String password,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/auth/join',
        data: {'code': code.trim(), 'name': name.trim(), 'email': email.trim(), 'password': password},
      );
      return AuthSession.fromJson(res.data!);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// Changes the signed-in person's password. The server signs every other
  /// device out and returns a new session for this one. A wrong current
  /// password throws with code `wrong_password`.
  Future<AuthSession> changePassword({required String current, required String newPassword}) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/auth/password',
        data: {'current_password': current, 'new_password': newPassword},
      );
      return AuthSession.fromJson(res.data!);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// An owner who forgot their password chooses a new one with a reset code
  /// from NK Flow, and is signed in. Errors: `not_owner`, `invalid_code`,
  /// `code_expired`, `not_connected`, `control_unreachable`.
  Future<AuthSession> ownerReset({required String email, required String code, required String newPassword}) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/auth/owner-reset',
        data: {'email': email.trim(), 'code': code.trim(), 'new_password': newPassword},
      );
      return AuthSession.fromJson(res.data!);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<User> me() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/me');
      return User.fromJson(res.data!);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
