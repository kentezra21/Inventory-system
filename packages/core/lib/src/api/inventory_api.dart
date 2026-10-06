import 'package:dio/dio.dart';

import '../models/stock.dart';
import 'api_exception.dart';

/// Which stock levels to list.
enum StockFilter { all, low, out }

/// One line of an adjustment: either a signed [delta] or the [counted]
/// quantity found on the shelf.
class StockAdjustment {
  const StockAdjustment.delta(this.productId, double this.delta) : counted = null;
  const StockAdjustment.counted(this.productId, double this.counted) : delta = null;

  final String productId;
  final double? delta;
  final double? counted;

  Map<String, dynamic> toJson() => {'product_id': productId, 'delta': ?delta, 'counted': ?counted};
}

/// "2026-10-06".
String dateOnly(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// Stock entry and stock checks only work while a manager has this on.
class CaptureMode {
  const CaptureMode({required this.on, this.since, this.until, this.changedBy = ''});

  factory CaptureMode.fromJson(Map<String, dynamic> j) => CaptureMode(
    on: j['on'] as bool? ?? false,
    since: j['since'] == null ? null : DateTime.parse(j['since'] as String).toLocal(),
    until: j['until'] == null ? null : DateTime.parse(j['until'] as String).toLocal(),
    changedBy: j['changed_by'] as String? ?? '',
  );

  final bool on;
  final DateTime? since;

  /// Null: until a manager turns it off.
  final DateTime? until;
  final String changedBy;
}

class InventoryApi {
  const InventoryApi(this._dio);

  final Dio _dio;

  Future<List<Location>> locations() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/locations');
    return (res.data!['items'] as List).map((e) => Location.fromJson(e as Map<String, dynamic>)).toList();
  });

  Future<StockLevels> levels({
    String query = '',
    StockFilter filter = StockFilter.all,
    String? locationId,
    int limit = 200,
    int offset = 0,
  }) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/inventory/levels',
      queryParameters: {
        if (query.isNotEmpty) 'q': query,
        if (filter != StockFilter.all) 'status': filter.name,
        'location_id': ?locationId,
        'limit': limit,
        'offset': offset,
      },
    );
    final data = res.data!;
    return StockLevels(
      items: (data['items'] as List).map((e) => StockLevel.fromJson(e as Map<String, dynamic>)).toList(),
      summary: StockSummary.fromJson(data['summary'] as Map<String, dynamic>),
      locationId: data['location_id'] as String,
    );
  });

  /// Newest first.
  Future<List<StockMovement>> movements({String? productId, int limit = 50}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/inventory/movements',
      queryParameters: {'product_id': ?productId, 'limit': limit},
    );
    return (res.data!['items'] as List).map((e) => StockMovement.fromJson(e as Map<String, dynamic>)).toList();
  });

  /// Adds received quantities (all > 0), keyed by product id, in one batch.
  /// [expiry] gives the goods' expiry date per product (Pro).
  Future<List<StockMovement>> receive(
    Map<String, double> quantities, {
    String note = '',
    String? locationId,
    Map<String, DateTime> expiry = const {},
  }) => _record({
    'type': 'receive',
    'note': note,
    'location_id': ?locationId,
    'items': [
      for (final MapEntry(:key, :value) in quantities.entries)
        {'product_id': key, 'quantity': value, if (expiry[key] != null) 'expiry_date': dateOnly(expiry[key]!)},
    ],
  });

  /// Whether stock can be entered right now.
  Future<CaptureMode> captureMode() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/inventory/capture-mode');
    return CaptureMode.fromJson(res.data!);
  });

  /// Managers: turn stock capture on (for [hours], or until turned off) or off.
  Future<CaptureMode> setCaptureMode(bool on, {int? hours}) => _call(() async {
    final res = await _dio.put<Map<String, dynamic>>('/inventory/capture-mode', data: {'on': on, 'hours': ?hours});
    return CaptureMode.fromJson(res.data!);
  });

  /// Applies adjustments atomically; the whole batch fails if any product
  /// would go below zero.
  Future<List<StockMovement>> adjust(List<StockAdjustment> items, {String note = '', String? locationId}) => _record({
    'type': 'adjust',
    'note': note,
    'location_id': ?locationId,
    'items': [for (final i in items) i.toJson()],
  });

  Future<List<StockMovement>> _record(Map<String, dynamic> body) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/inventory/movements', data: body);
    return (res.data!['items'] as List).map((e) => StockMovement.fromJson(e as Map<String, dynamic>)).toList();
  });

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
