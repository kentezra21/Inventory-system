import 'package:dio/dio.dart';

import 'api_exception.dart';

/// Registers this phone for the shop's low-stock alerts (Pro). The shop's
/// server passes alerts to NK Flow, which delivers them through Firebase,
/// so they arrive away from the shop and with the app closed.
class PushApi {
  PushApi(this._dio);

  final Dio _dio;

  Future<void> register(String token, {required String platform}) => _call(
    () => _dio.post<void>('/push/devices', data: {'token': token, 'platform': platform}),
  );

  Future<void> unregister(String token) => _call(() => _dio.delete<void>('/push/devices', data: {'token': token}));

  Future<void> _call(Future<void> Function() fn) async {
    try {
      await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
