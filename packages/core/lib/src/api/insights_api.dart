import 'package:dio/dio.dart';

import 'api_exception.dart';
import 'sales_api.dart' show DayRange;

DateTime? _time(Object? v) => v == null ? null : DateTime.parse(v as String).toLocal();
double? _double(Object? v) => (v as num?)?.toDouble();
int _int(Object? v) => (v as num?)?.toInt() ?? 0;

/// One day of someone's sales.
class DaySales {
  const DaySales({required this.date, required this.totalCents, required this.saleCount});

  factory DaySales.fromJson(Map<String, dynamic> j) => DaySales(
    date: DateTime.parse(j['date'] as String),
    totalCents: _int(j['total_cents']),
    saleCount: _int(j['sale_count']),
  );

  final DateTime date;
  final int totalCents;
  final int saleCount;
}

/// One employee's selling over a period.
class StaffPerformance {
  const StaffPerformance({
    required this.id,
    required this.name,
    required this.role,
    required this.saleCount,
    required this.totalCents,
    required this.discountCents,
    required this.items,
    required this.avgTicketCents,
    required this.itemsPerSale,
    required this.daysWorked,
    required this.perDayCents,
    required this.customers,
    required this.daily,
    this.lastSale,
  });

  factory StaffPerformance.fromJson(Map<String, dynamic> j) => StaffPerformance(
    id: j['id'] as String,
    name: j['name'] as String,
    role: j['role'] as String? ?? '',
    saleCount: _int(j['sale_count']),
    totalCents: _int(j['total_cents']),
    discountCents: _int(j['discount_cents']),
    items: _double(j['items']) ?? 0,
    avgTicketCents: _int(j['avg_ticket_cents']),
    itemsPerSale: _double(j['items_per_sale']) ?? 0,
    daysWorked: _int(j['days_worked']),
    perDayCents: _int(j['per_day_cents']),
    customers: _int(j['customers']),
    lastSale: _time(j['last_sale']),
    daily: ((j['daily'] as List?) ?? const []).map((e) => DaySales.fromJson(e as Map<String, dynamic>)).toList(),
  );

  final String id;
  final String name;
  final String role;
  final int saleCount;
  final int totalCents;
  final int discountCents;
  final double items;
  final int avgTicketCents;
  final double itemsPerSale;
  final int daysWorked;

  /// Average on the days they sold.
  final int perDayCents;

  /// Sales with a customer recorded.
  final int customers;
  final DateTime? lastSale;
  final List<DaySales> daily;
}

class CustomerPerformance {
  const CustomerPerformance({
    required this.phone,
    required this.name,
    required this.visits,
    required this.totalCents,
    required this.avgTicketCents,
    required this.firstVisit,
    required this.lastVisit,
    required this.returning,
  });

  factory CustomerPerformance.fromJson(Map<String, dynamic> j) => CustomerPerformance(
    phone: j['phone'] as String,
    name: j['name'] as String? ?? '',
    visits: _int(j['visits']),
    totalCents: _int(j['total_cents']),
    avgTicketCents: _int(j['avg_ticket_cents']),
    firstVisit: _time(j['first_visit'])!,
    lastVisit: _time(j['last_visit'])!,
    returning: j['returning'] as bool? ?? false,
  );

  final String phone;
  final String name;
  final int visits;
  final int totalCents;
  final int avgTicketCents;
  final DateTime firstVisit;
  final DateTime lastVisit;

  /// Also bought before the period.
  final bool returning;
}

class CustomerSummary {
  const CustomerSummary({
    this.customers = 0,
    this.returning = 0,
    this.identifiedSales = 0,
    this.identifiedCents = 0,
    this.allSales = 0,
    this.allCents = 0,
  });

  factory CustomerSummary.fromJson(Map<String, dynamic> j) => CustomerSummary(
    customers: _int(j['customers']),
    returning: _int(j['returning']),
    identifiedSales: _int(j['identified_sales']),
    identifiedCents: _int(j['identified_cents']),
    allSales: _int(j['all_sales']),
    allCents: _int(j['all_cents']),
  );

  final int customers;
  final int returning;
  final int identifiedSales;
  final int identifiedCents;
  final int allSales;
  final int allCents;
}

/// How a product sells compared with the rest of the shop.
enum Pace {
  fast,
  steady,
  slow,
  notSelling,
  idle;

  static Pace parse(Object? v) => switch (v) {
    'fast' => fast,
    'slow' => slow,
    'not_selling' => notSelling,
    'idle' => idle,
    _ => steady,
  };

  String get label => switch (this) {
    fast => 'Fast',
    steady => 'Steady',
    slow => 'Slow',
    notSelling => 'Not selling',
    idle => 'No stock',
  };
}

class ProductInsight {
  const ProductInsight({
    required this.id,
    required this.name,
    required this.sku,
    required this.onHand,
    required this.units,
    required this.revenueCents,
    required this.perDay,
    required this.pace,
    this.daysOfCover,
    this.lastSale,
    this.daysSinceSale,
    this.avgDaysToSell,
    this.deliveriesTimed = 0,
    this.currentSoldShare,
    this.currentDays,
  });

  factory ProductInsight.fromJson(Map<String, dynamic> j) => ProductInsight(
    id: j['id'] as String,
    name: j['name'] as String,
    sku: j['sku'] as String? ?? '',
    onHand: _double(j['on_hand']) ?? 0,
    units: _double(j['units']) ?? 0,
    revenueCents: _int(j['revenue_cents']),
    perDay: _double(j['per_day']) ?? 0,
    pace: Pace.parse(j['pace']),
    daysOfCover: _double(j['days_of_cover']),
    lastSale: _time(j['last_sale']),
    daysSinceSale: _double(j['days_since_sale']),
    avgDaysToSell: _double(j['avg_days_to_sell']),
    deliveriesTimed: _int(j['deliveries_timed']),
    currentSoldShare: _double(j['current_sold_share']),
    currentDays: _double(j['current_days']),
  );

  final String id;
  final String name;
  final String sku;
  final double onHand;

  /// Sold in the window.
  final double units;
  final int revenueCents;
  final double perDay;
  final Pace pace;
  final double? daysOfCover;
  final DateTime? lastSale;
  final double? daysSinceSale;

  /// Average days a delivery took to sell out (last 180 days).
  final double? avgDaysToSell;
  final int deliveriesTimed;

  /// Of the oldest delivery still on the shelf: how much has sold (0..1),
  /// and how long ago it arrived.
  final double? currentSoldShare;
  final double? currentDays;
}

/// Stock that arrived together and how it has sold since.
class Delivery {
  const Delivery({
    required this.receivedAt,
    required this.qty,
    required this.remaining,
    this.expiry,
    this.soldOutAt,
    this.opening = false,
  });

  factory Delivery.fromJson(Map<String, dynamic> j) => Delivery(
    receivedAt: _time(j['received_at'])!,
    qty: _double(j['qty']) ?? 0,
    remaining: _double(j['remaining']) ?? 0,
    expiry: _time(j['expiry_date']),
    soldOutAt: _time(j['sold_out_at']),
    opening: j['opening'] as bool? ?? false,
  );

  final DateTime receivedAt;
  final double qty;
  final double remaining;
  final DateTime? expiry;
  final DateTime? soldOutAt;

  /// Stock already there when the history starts.
  final bool opening;

  double get sold => qty - remaining;
  Duration? get timeToSell => soldOutAt?.difference(receivedAt);
}

class ExpiringStock {
  const ExpiringStock({
    required this.productId,
    required this.name,
    required this.sku,
    required this.expiryDate,
    required this.daysLeft,
    required this.remaining,
    required this.priceCents,
    required this.costCents,
  });

  factory ExpiringStock.fromJson(Map<String, dynamic> j) => ExpiringStock(
    productId: j['product_id'] as String,
    name: j['name'] as String,
    sku: j['sku'] as String? ?? '',
    expiryDate: DateTime.parse(j['expiry_date'] as String),
    daysLeft: _int(j['days_left']),
    remaining: _double(j['remaining']) ?? 0,
    priceCents: _int(j['price_cents']),
    costCents: _int(j['cost_cents']),
  );

  final String productId;
  final String name;
  final String sku;
  final DateTime expiryDate;

  /// Negative once expired.
  final int daysLeft;
  final double remaining;
  final int priceCents;
  final int costCents;

  bool get expired => daysLeft < 0;
}

/// Pro reports: staff, customers, products, deliveries and expiring stock.
class InsightsApi {
  const InsightsApi(this._dio);

  final Dio _dio;

  Map<String, Object> get _clock => {'utc_offset': DateTime.now().timeZoneOffset.inMinutes};

  Future<List<StaffPerformance>> staff(DayRange range) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/staff',
      queryParameters: {...range.toQuery(), ..._clock},
    );
    return (res.data!['items'] as List).map((e) => StaffPerformance.fromJson(e as Map<String, dynamic>)).toList();
  });

  Future<(List<CustomerPerformance>, CustomerSummary)> customers(DayRange range, {int limit = 50}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/customers',
      queryParameters: {...range.toQuery(), 'limit': limit},
    );
    return (
      (res.data!['items'] as List).map((e) => CustomerPerformance.fromJson(e as Map<String, dynamic>)).toList(),
      CustomerSummary.fromJson((res.data!['summary'] as Map).cast<String, dynamic>()),
    );
  });

  Future<List<ProductInsight>> products({int days = 30}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/reports/products', queryParameters: {'days': days});
    return (res.data!['items'] as List).map((e) => ProductInsight.fromJson(e as Map<String, dynamic>)).toList();
  });

  /// A product's deliveries, newest first.
  Future<List<Delivery>> deliveries(String productId, {int days = 180}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/products/$productId/deliveries',
      queryParameters: {'days': days},
    );
    return (res.data!['items'] as List).map((e) => Delivery.fromJson(e as Map<String, dynamic>)).toList();
  });

  /// Dated stock left on the shelf that expires within [days] (or has).
  Future<List<ExpiringStock>> expiring({int days = 30}) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/inventory/expiring', queryParameters: {'days': days, ..._clock});
    return (res.data!['items'] as List).map((e) => ExpiringStock.fromJson(e as Map<String, dynamic>)).toList();
  });

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
