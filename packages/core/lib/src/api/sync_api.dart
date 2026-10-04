import 'dart:async';

import 'package:dio/dio.dart';

import '../models/product.dart';
import '../models/sale.dart';
import 'api_exception.dart';

/// A product from the catalog feed; [deleted] ones should be dropped locally.
class CatalogChange {
  const CatalogChange(this.product, {this.deleted = false});

  factory CatalogChange.fromJson(Map<String, dynamic> json) =>
      CatalogChange(Product.fromJson(json), deleted: json['deleted'] == true);

  final Product product;
  final bool deleted;
}

class CatalogPage {
  const CatalogPage({required this.items, required this.nextCursor, required this.hasMore});

  factory CatalogPage.fromJson(Map<String, dynamic> json) => CatalogPage(
    items: [for (final e in json['items'] as List) CatalogChange.fromJson(e as Map<String, dynamic>)],
    nextCursor: json['next_cursor'] as String? ?? '',
    hasMore: json['has_more'] == true,
  );

  final List<CatalogChange> items;

  /// Pass back as `since` on the next call.
  final String nextCursor;
  final bool hasMore;
}

enum UploadStatus { created, duplicate, rejected }

/// What the server did with one uploaded sale. Created and duplicate both
/// mean it is recorded; a rejected sale will never be accepted as sent.
class UploadResult {
  const UploadResult({required this.clientSaleId, required this.status, this.error, this.sale});

  factory UploadResult.fromJson(Map<String, dynamic> json) => UploadResult(
    clientSaleId: json['client_sale_id'] as String,
    status: UploadStatus.values.byName(json['status'] as String),
    error: json['error'] as String?,
    sale: json['sale'] == null ? null : Sale.fromJson(json['sale'] as Map<String, dynamic>),
  );

  final String clientSaleId;
  final UploadStatus status;
  final String? error;
  final Sale? sale;

  bool get recorded => status != UploadStatus.rejected;
}

/// Offline POS sync: pull catalog changes and stock, push sales made at the
/// till.
class SyncApi {
  const SyncApi(this._dio);

  final Dio _dio;

  static const maxBatch = 50;

  Future<CatalogPage> catalog({String since = '', int limit = 500}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/sync/catalog',
      queryParameters: {if (since.isNotEmpty) 'since': since, 'limit': limit},
    );
    return CatalogPage.fromJson(res.data!);
  });

  /// On-hand stock per tracked product.
  Future<Map<String, double>> stock() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/sync/stock');
    return {
      for (final e in (res.data!['items'] as List).cast<Map<String, dynamic>>())
        e['product_id'] as String: (e['qty'] as num).toDouble(),
    };
  });

  /// Uploads up to [maxBatch] sales. Safe to retry: sales already recorded
  /// come back as duplicates. A [timeout] bounds the whole request, so the
  /// till isn't held up on a bad connection.
  Future<List<UploadResult>> uploadSales(List<SaleDraft> sales, {Duration? timeout}) => _call(() async {
    final request = _dio.post<Map<String, dynamic>>(
      '/sync/sales',
      data: {
        'sales': [for (final s in sales) s.toJson()],
      },
    );
    final res = await (timeout == null ? request : request.timeout(timeout));
    return [for (final e in res.data!['results'] as List) UploadResult.fromJson(e as Map<String, dynamic>)];
  });

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    } on TimeoutException {
      throw const ApiException('The server took too long to answer.');
    }
  }
}
