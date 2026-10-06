import 'package:dio/dio.dart';

/// An error from the backend, or a network failure (statusCode == null).
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.code});

  factory ApiException.fromDio(DioException e) {
    final response = e.response;
    if (response == null) {
      return switch (e.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => const ApiException(
          'The connection is too slow right now. Check your network and try again.',
          code: 'timeout',
        ),
        DioExceptionType.cancel => const ApiException('Cancelled.', code: 'cancelled'),
        _ => const ApiException('Cannot reach the server. Check your connection.', code: 'offline'),
      };
    }
    final status = response.statusCode ?? 0;
    if (status >= 500 && !(response.data is Map && (response.data as Map)['error'] is Map)) {
      return ApiException('The server had a problem ($status). Try again in a moment.', statusCode: status);
    }
    final data = response.data;
    if (data is Map && data['error'] is Map) {
      final err = data['error'] as Map;
      return ApiException(
        err['message']?.toString() ?? 'Request failed',
        statusCode: response.statusCode,
        code: err['code']?.toString(),
      );
    }
    return ApiException('Request failed (${response.statusCode})', statusCode: response.statusCode);
  }

  final String message;
  final int? statusCode;

  /// Stable error code from the API, e.g. `not_found`, `conflict`.
  final String? code;

  /// No answer from the server: offline, unreachable or too slow.
  bool get isNetworkError => statusCode == null && code != 'cancelled';

  bool get isTimeout => code == 'timeout';
  bool get isNotFound => statusCode == 404;
  bool get isConflict => statusCode == 409;
  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}
