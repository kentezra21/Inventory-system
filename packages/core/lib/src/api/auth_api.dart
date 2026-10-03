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

  Future<User> me() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/me');
      return User.fromJson(res.data!);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
