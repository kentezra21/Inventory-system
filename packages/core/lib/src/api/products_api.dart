import 'package:dio/dio.dart';

import '../models/product.dart';
import 'api_exception.dart';

class ProductsApi {
  const ProductsApi(this._dio);

  final Dio _dio;

  Future<List<Product>> list({String query = '', int limit = 50, int offset = 0}) => _call(() async {
        final res = await _dio.get<Map<String, dynamic>>(
          '/products',
          queryParameters: {if (query.isNotEmpty) 'q': query, 'limit': limit, 'offset': offset},
        );
        return (res.data!['items'] as List).map((e) => Product.fromJson(e as Map<String, dynamic>)).toList();
      });

  Future<Product> get(String id) => _call(() async {
        final res = await _dio.get<Map<String, dynamic>>('/products/$id');
        return Product.fromJson(res.data!);
      });

  /// Resolves a scanned barcode, or returns null if no product has it.
  Future<Product?> byBarcode(String barcode) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/products/by-barcode/${Uri.encodeComponent(barcode)}');
      return Product.fromJson(res.data!);
    } on DioException catch (e) {
      final err = ApiException.fromDio(e);
      if (err.isNotFound) return null;
      throw err;
    }
  }

  Future<Product> create(ProductDraft draft) => _call(() async {
        final res = await _dio.post<Map<String, dynamic>>('/products', data: draft.toJson());
        return Product.fromJson(res.data!);
      });

  /// Partial update; pass only the fields to change (snake_case keys).
  Future<Product> update(String id, Map<String, dynamic> changes) => _call(() async {
        final res = await _dio.patch<Map<String, dynamic>>('/products/$id', data: changes);
        return Product.fromJson(res.data!);
      });

  Future<Product> addBarcode(String id, String barcode) => _call(() async {
        final res = await _dio.post<Map<String, dynamic>>('/products/$id/barcodes', data: {'barcode': barcode});
        return Product.fromJson(res.data!);
      });

  Future<Product> removeBarcode(String id, String barcode) => _call(() async {
        final res = await _dio.delete<Map<String, dynamic>>(
          '/products/$id/barcodes/${Uri.encodeComponent(barcode)}',
        );
        return Product.fromJson(res.data!);
      });

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
