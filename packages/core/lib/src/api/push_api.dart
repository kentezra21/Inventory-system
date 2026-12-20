import 'package:dio/dio.dart';

import 'api_exception.dart';

/// Registers this phone for the shop's alerts (Pro): low stock, and sales if
/// the phone chooses. The shop's server passes alerts to NK Flow, which
/// delivers them through Firebase, so they arrive away from the shop and
/// with the app closed.
class PushApi {
  PushApi(this._dio);

  final Dio _dio;

  /// Registers (or refreshes) this phone. [sales] turns its sales alerts on
  /// or off; left out, the phone keeps its choice (new phones: on for the
  /// owner, off for managers). Returns whether it gets sales alerts.
  Future<bool> register(String token, {required String platform, bool? sales}) async {
    try {
      final res = await _dio.post<Object?>(
        '/push/devices',
        data: {'token': token, 'platform': platform, 'sales': ?sales},
      );
      final data = res.data;
      return data is Map && data['sales'] == true;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<void> unregister(String token) => _call(() => _dio.delete<void>('/push/devices', data: {'token': token}));

  Future<void> _call(Future<void> Function() fn) async {
    try {
      await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
