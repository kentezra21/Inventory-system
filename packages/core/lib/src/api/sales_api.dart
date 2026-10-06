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

  /// The same length of time just before this one, for "vs. last period".
  DayRange get previous => DayRange(from.subtract(to.difference(from)), from);

  Map<String, String> toQuery() => {'from': from.toUtc().toIso8601String(), 'to': to.toUtc().toIso8601String()};

  @override
  bool operator ==(Object other) => other is DayRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// Optional narrowing of a sales query. Managers may pick a cashier; a
/// cashier is always limited to their own sales by the server.
Map<String, String> _scope({String? locationId, String? cashierId}) => {
  'location_id': ?locationId,
  'cashier_id': ?cashierId,
};

/// One time someone opened or reprinted a receipt.
class ReceiptCopy {
  const ReceiptCopy({required this.userName, required this.reason, required this.createdAt});

  factory ReceiptCopy.fromJson(Map<String, dynamic> j) => ReceiptCopy(
    userName: j['user_name'] as String,
    reason: j['reason'] as String? ?? '',
    createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
  );

  final String userName;
  final String reason;
  final DateTime createdAt;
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
  Future<List<Sale>> list(DayRange range, {int limit = 50, String? locationId, String? cashierId}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/sales',
      queryParameters: {
        ...range.toQuery(),
        ..._scope(locationId: locationId, cashierId: cashierId),
        'limit': limit,
      },
    );
    return (res.data!['items'] as List).map((e) => Sale.fromJson(e as Map<String, dynamic>)).toList();
  });

  /// Receipts newest first, matching [q] against the receipt number, the
  /// customer's phone or name and the cashier. Older than two days needs the
  /// plan's receipt archive.
  Future<List<Sale>> search(DayRange range, {String q = '', int limit = 50, int offset = 0, String? cashierId}) =>
      _call(() async {
        final res = await _dio.get<Map<String, dynamic>>(
          '/sales',
          queryParameters: {
            ...range.toQuery(),
            ..._scope(cashierId: cashierId),
            if (q.isNotEmpty) 'q': q,
            'limit': limit,
            'offset': offset,
          },
        );
        return (res.data!['items'] as List).map((e) => Sale.fromJson(e as Map<String, dynamic>)).toList();
      });

  /// Logs that a copy of a receipt was opened or reprinted, for auditing.
  Future<List<ReceiptCopy>> recordCopy(String saleId, {String reason = ''}) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/sales/$saleId/copies', data: {'reason': reason});
    return _copies(res.data!);
  });

  /// Who opened copies of a receipt (managers, Pro).
  Future<List<ReceiptCopy>> copies(String saleId) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/sales/$saleId/copies');
    return _copies(res.data!);
  });

  List<ReceiptCopy> _copies(Map<String, dynamic> j) =>
      (j['items'] as List).map((e) => ReceiptCopy.fromJson(e as Map<String, dynamic>)).toList();

  /// Cashiers get their own totals; managers get everyone's, with cost.
  Future<SalesSummary> summary(DayRange range, {String? locationId, String? cashierId}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/sales/summary',
      queryParameters: {
        ...range.toQuery(),
        ..._scope(locationId: locationId, cashierId: cashierId),
      },
    );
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
  Future<List<DayTotal>> daily({int days = 14, String? locationId, String? cashierId}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/daily',
      queryParameters: {
        'days': days,
        ..._clock(),
        ..._scope(locationId: locationId, cashierId: cashierId),
      },
    );
    return (res.data!['items'] as List).map((e) => DayTotal.fromJson(e as Map<String, dynamic>)).toList();
  });

  /// Revenue per hour of the day (24 entries) for the sales in [range],
  /// grouped in the device's time zone. Over several days, each hour sums
  /// across the days.
  Future<List<HourTotal>> hourly(DayRange range, {String? locationId, String? cashierId}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/hourly',
      queryParameters: {
        ...range.toQuery(),
        ..._clock(),
        ..._scope(locationId: locationId, cashierId: cashierId),
      },
    );
    return (res.data!['items'] as List).map((e) => HourTotal.fromJson(e as Map<String, dynamic>)).toList();
  });

  /// Each cashier's sales in [range], biggest first.
  Future<List<GroupTotal>> byCashier(DayRange range, {String? locationId}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/by-cashier',
      queryParameters: {
        ...range.toQuery(),
        ..._scope(locationId: locationId),
      },
    );
    return (res.data!['items'] as List).map((e) => GroupTotal.fromJson(e as Map<String, dynamic>)).toList();
  });

  /// Each location's sales in [range], biggest first. [locationId] narrows
  /// it to one location, so a filtered dashboard stays consistent.
  Future<List<GroupTotal>> byLocation(DayRange range, {String? locationId, String? cashierId}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/by-location',
      queryParameters: {
        ...range.toQuery(),
        ..._scope(locationId: locationId, cashierId: cashierId),
      },
    );
    return (res.data!['items'] as List).map((e) => GroupTotal.fromJson(e as Map<String, dynamic>)).toList();
  });

  Future<List<TopProduct>> topProducts(DayRange range, {int limit = 5, String? locationId, String? cashierId}) =>
      _call(() async {
        final res = await _dio.get<Map<String, dynamic>>(
          '/reports/top-products',
          queryParameters: {
            ...range.toQuery(),
            ..._scope(locationId: locationId, cashierId: cashierId),
            'limit': limit,
          },
        );
        return (res.data!['items'] as List).map((e) => TopProduct.fromJson(e as Map<String, dynamic>)).toList();
      });

  /// Days and hours follow the device's clock, not UTC.
  Map<String, Object> _clock() => {'utc_offset': DateTime.now().timeZoneOffset.inMinutes};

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
