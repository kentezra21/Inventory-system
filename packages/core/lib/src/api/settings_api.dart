import 'package:dio/dio.dart';

import '../printing/receipt_layout.dart';
import 'api_exception.dart';

/// Shop-wide settings kept on the server.
class SettingsApi {
  const SettingsApi(this._dio);

  final Dio _dio;

  /// The shop's receipt header and footer. Any signed-in user may read it.
  Future<ReceiptHeader> receipt() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/settings/receipt');
    return ReceiptHeader.fromJson(res.data!);
  });

  /// Owners, admins and managers only.
  Future<ReceiptHeader> saveReceipt(ReceiptHeader header) => _call(() async {
    final res = await _dio.put<Map<String, dynamic>>('/settings/receipt', data: header.toJson());
    return ReceiptHeader.fromJson(res.data!);
  });

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
