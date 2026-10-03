import 'package:dio/dio.dart';

/// An error from the backend, or a network failure (statusCode == null).
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.code});

  factory ApiException.fromDio(DioException e) {
    final response = e.response;
    if (response == null) {
      return const ApiException('Cannot reach the server. Check your connection.');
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

  bool get isNetworkError => statusCode == null;
  bool get isNotFound => statusCode == 404;
  bool get isConflict => statusCode == 409;
  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}
