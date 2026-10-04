import 'package:dio/dio.dart';

import '../models/report.dart';
import '../models/sale.dart';
import 'api_exception.dart';

/// A time range sent as RFC 3339; use [DayRange.today] for "today" in the
/// device's local time.
class DayRange {
  const DayRange(this.from, this.to);

  factory DayRange.today([DateTime? now]) {
    final n = now ?? DateTime.now();
    final start = DateTime(n.year, n.month, n.day);
    return DayRange(start, start.add(const Duration(days: 1)));
  }

  final DateTime from;
  final DateTime to;

  Map<String, String> toQuery() => {'from': from.toUtc().toIso8601String(), 'to': to.toUtc().toIso8601String()};

  @override
  bool operator ==(Object other) => other is DayRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

class SalesApi {
  const SalesApi(this._dio);

  final Dio _dio;

  /// Records a sale. Safe to retry with the same draft.
  Future<Sale> create(SaleDraft draft) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/sales', data: draft.toJson());
    return Sale.fromJson(res.data!);
  });

  Future<Sale> get(String id) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/sales/$id');
    return Sale.fromJson(res.data!);
  });

  /// Newest first. Cashiers only get their own sales.
  Future<List<Sale>> list(DayRange range, {int limit = 50}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/sales', queryParameters: {...range.toQuery(), 'limit': limit});
    return (res.data!['items'] as List).map((e) => Sale.fromJson(e as Map<String, dynamic>)).toList();
  });

  /// Cashiers get their own totals; managers get everyone's, with cost.
  Future<SalesSummary> summary(DayRange range) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/sales/summary', queryParameters: range.toQuery());
    return SalesSummary.fromJson(res.data!);
  });

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}

/// Owner, admin and manager reports.
class ReportsApi {
  const ReportsApi(this._dio);

  final Dio _dio;

  /// One entry per day for the last [days] days, grouped in the device's
  /// time zone.
  Future<List<DayTotal>> daily({int days = 14}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/daily',
      queryParameters: {'days': days, 'utc_offset': DateTime.now().timeZoneOffset.inMinutes},
    );
    return (res.data!['items'] as List).map((e) => DayTotal.fromJson(e as Map<String, dynamic>)).toList();
  });

  Future<List<TopProduct>> topProducts(DayRange range, {int limit = 5}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/top-products',
      queryParameters: {...range.toQuery(), 'limit': limit},
    );
    return (res.data!['items'] as List).map((e) => TopProduct.fromJson(e as Map<String, dynamic>)).toList();
  });

  Future<StockValue> stockValue() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/reports/stock-value');
    return StockValue.fromJson(res.data!);
  });

  /// Sales rate over the last [days] days; suggested orders cover [cover] days.
  Future<List<StockForecast>> forecast({int days = 28, int cover = 14}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/forecast',
      queryParameters: {'days': days, 'cover': cover},
    );
    return (res.data!['items'] as List).map((e) => StockForecast.fromJson(e as Map<String, dynamic>)).toList();
  });

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
