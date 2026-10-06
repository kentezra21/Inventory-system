import 'package:dio/dio.dart';

import '../auth/session_store.dart';
import '../models/auth_session.dart';

/// Configured [Dio] for the backend. It attaches the access token and, on a
/// 401, refreshes the token pair once and retries the request.
class ApiClient {
  /// [plainDio] is used for token refresh and retries; tests may inject both.
  ApiClient({required String baseUrl, required this._sessions, Dio? dio, Dio? plainDio, this.deviceId})
    : dio = dio ?? Dio(),
      _plainDio = plainDio ?? Dio() {
    this.dio.options
      ..baseUrl = '$baseUrl/api/v1'
      ..connectTimeout = const Duration(seconds: 10)
      ..receiveTimeout = const Duration(seconds: 20)
      ..contentType = Headers.jsonContentType;
    _plainDio.options
      ..baseUrl = this.dio.options.baseUrl
      ..contentType = Headers.jsonContentType;
    this.dio.interceptors.add(QueuedInterceptorsWrapper(onRequest: _onRequest, onError: _onError));
  }

  final Dio dio;
  final SessionStore _sessions;

  /// This install's id, sent as `X-Device-Id` so the server knows which
  /// devices may scan.
  final String Function()? deviceId;
  final Dio _plainDio;

  static const _retriedKey = 'auth_retried';

  void _onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final token = _sessions.current?.accessToken;
    if (token != null) options.headers['Authorization'] = 'Bearer $token';
    final device = deviceId?.call();
    if (device != null) options.headers['X-Device-Id'] = device;
    handler.next(options);
  }

  Future<void> _onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;
    final session = _sessions.current;
    final shouldRefresh =
        err.response?.statusCode == 401 &&
        session != null &&
        options.extra[_retriedKey] != true &&
        !options.path.startsWith('/auth/');
    if (!shouldRefresh) return handler.next(err);

    // A previously queued request may already have refreshed, or logged out.
    var current = _sessions.current;
    if (current == null) return handler.next(err);
    try {
      if (current.accessToken == session.accessToken) {
        final res = await _plainDio.post<Map<String, dynamic>>(
          '/auth/refresh',
          data: {'refresh_token': current.refreshToken},
        );
        current = AuthSession.fromJson(res.data!);
        await _sessions.save(current);
      }
      options
        ..extra[_retriedKey] = true
        ..headers['Authorization'] = 'Bearer ${current.accessToken}';
      // Retry on the interceptor-free client: going back through this queued
      // interceptor from inside onError would deadlock on a second 401.
      handler.resolve(await _plainDio.fetch<dynamic>(options));
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) await _sessions.clear();
      handler.next(e);
    }
  }
}
