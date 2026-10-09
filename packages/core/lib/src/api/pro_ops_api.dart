import 'package:dio/dio.dart';

import '../models/report.dart';
import '../models/sale.dart';
import 'api_exception.dart';
import 'sales_api.dart';

// Pro: credit sales, weekly and monthly reports, worker hours.

/// What customers owe now.
class CreditTotals {
  const CreditTotals({this.outstandingCents = 0, this.openSales = 0, this.customers = 0});

  factory CreditTotals.fromJson(Map<String, dynamic> j) => CreditTotals(
    outstandingCents: (j['outstanding_cents'] as num?)?.toInt() ?? 0,
    openSales: (j['open_sales'] as num?)?.toInt() ?? 0,
    customers: (j['customers'] as num?)?.toInt() ?? 0,
  );

  final int outstandingCents;
  final int openSales;
  final int customers;
}

/// Sales on credit, and what is owed in all.
class CreditList {
  const CreditList({required this.items, required this.totals});

  final List<Sale> items;
  final CreditTotals totals;
}

/// Which credit sales to list: [open] is unpaid and partly paid.
enum CreditFilter { open, unpaid, partial, paid, all }

class CreditApi {
  const CreditApi(this._dio);

  final Dio _dio;

  Future<CreditList> list({CreditFilter filter = CreditFilter.open, String q = '', int limit = 50, int offset = 0}) =>
      _call(() async {
        final res = await _dio.get<Map<String, dynamic>>(
          '/credit',
          queryParameters: {'status': filter.name, if (q.isNotEmpty) 'q': q, 'limit': limit, 'offset': offset},
        );
        return CreditList(
          items: [for (final s in res.data!['items'] as List) Sale.fromJson(s as Map<String, dynamic>)],
          totals: CreditTotals.fromJson(res.data!['totals'] as Map<String, dynamic>),
        );
      });

  /// A customer pays off some or all of what they owe on [saleId]. Returns
  /// the sale with its new balance.
  Future<Sale> pay(String saleId, {required PaymentMethod method, required int amountCents, String reference = ''}) =>
      _call(() async {
        final res = await _dio.post<Map<String, dynamic>>(
          '/sales/$saleId/credit-payments',
          data: {'method': method.name, 'amount_cents': amountCents, 'reference': reference},
        );
        return Sale.fromJson(res.data!);
      });
}

/// Credit given and collected in a report's period, and owed now.
class PeriodCredit {
  const PeriodCredit({this.givenCents = 0, this.collectedCents = 0, this.outstandingCents = 0, this.openSales = 0});

  factory PeriodCredit.fromJson(Map<String, dynamic> j) => PeriodCredit(
    givenCents: (j['given_cents'] as num?)?.toInt() ?? 0,
    collectedCents: (j['collected_cents'] as num?)?.toInt() ?? 0,
    outstandingCents: (j['outstanding_cents'] as num?)?.toInt() ?? 0,
    openSales: (j['open_sales'] as num?)?.toInt() ?? 0,
  );

  final int givenCents;
  final int collectedCents;
  final int outstandingCents;
  final int openSales;
}

/// A weekly or monthly report.
class PeriodReport {
  const PeriodReport({
    required this.range,
    required this.summary,
    required this.days,
    required this.topProducts,
    required this.byCashier,
    required this.credit,
  });

  factory PeriodReport.fromJson(DayRange range, Map<String, dynamic> j) => PeriodReport(
    range: range,
    summary: SalesSummary.fromJson(j['summary'] as Map<String, dynamic>),
    days: [for (final d in j['days'] as List? ?? const []) DayTotal.fromJson(d as Map<String, dynamic>)],
    topProducts: [
      for (final t in j['top_products'] as List? ?? const []) TopProduct.fromJson(t as Map<String, dynamic>),
    ],
    byCashier: [for (final g in j['by_cashier'] as List? ?? const []) GroupTotal.fromJson(g as Map<String, dynamic>)],
    credit: PeriodCredit.fromJson(j['credit'] as Map<String, dynamic>? ?? const {}),
  );

  final DayRange range;
  final SalesSummary summary;
  final List<DayTotal> days;
  final List<TopProduct> topProducts;
  final List<GroupTotal> byCashier;
  final PeriodCredit credit;
}

/// A stretch of work, from clocking in to clocking out.
class Shift {
  const Shift({
    required this.id,
    required this.userId,
    required this.userName,
    required this.startedAt,
    this.endedAt,
    this.endedBy = '',
    this.seconds = 0,
  });

  factory Shift.fromJson(Map<String, dynamic> j) => Shift(
    id: j['id'] as String,
    userId: j['user_id'] as String,
    userName: j['user_name'] as String? ?? '',
    startedAt: DateTime.parse(j['started_at'] as String).toLocal(),
    endedAt: j['ended_at'] == null ? null : DateTime.parse(j['ended_at'] as String).toLocal(),
    endedBy: j['ended_by'] as String? ?? '',
    seconds: (j['seconds'] as num?)?.toDouble() ?? 0,
  );

  final String id;
  final String userId;
  final String userName;
  final DateTime startedAt;
  final DateTime? endedAt;

  /// The manager who clocked it out, when the worker didn't.
  final String endedBy;

  /// Worked so far (to now while open), as the server counted it.
  final double seconds;

  bool get open => endedAt == null;

  Duration workedAt(DateTime now) => (endedAt ?? now).difference(startedAt);
}

/// One person's hours in a period.
class PersonHours {
  const PersonHours({
    required this.userId,
    required this.name,
    required this.role,
    required this.seconds,
    required this.shifts,
    required this.onShift,
  });

  factory PersonHours.fromJson(Map<String, dynamic> j) => PersonHours(
    userId: j['user_id'] as String,
    name: j['name'] as String? ?? '',
    role: j['role'] as String? ?? '',
    seconds: (j['seconds'] as num?)?.toDouble() ?? 0,
    shifts: (j['shifts'] as num?)?.toInt() ?? 0,
    onShift: j['on_shift'] as bool? ?? false,
  );

  final String userId;
  final String name;
  final String role;
  final double seconds;
  final int shifts;
  final bool onShift;

  double get hours => seconds / 3600;
}

class HoursReport {
  const HoursReport({required this.people, required this.shifts});

  factory HoursReport.fromJson(Map<String, dynamic> j) => HoursReport(
    people: [for (final p in j['people'] as List? ?? const []) PersonHours.fromJson(p as Map<String, dynamic>)],
    shifts: [for (final s in j['shifts'] as List? ?? const []) Shift.fromJson(s as Map<String, dynamic>)],
  );

  final List<PersonHours> people;
  final List<Shift> shifts;
}

class ShiftsApi {
  const ShiftsApi(this._dio);

  final Dio _dio;

  /// The signed-in person's open shift, or null when clocked out.
  Future<Shift?> mine() => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/shifts/me');
    final s = res.data!['shift'];
    return s == null ? null : Shift.fromJson(s as Map<String, dynamic>);
  });

  Future<Shift> clockIn() => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/shifts/clock-in');
    return Shift.fromJson(res.data!['shift'] as Map<String, dynamic>);
  });

  Future<Shift> clockOut() => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>('/shifts/clock-out');
    return Shift.fromJson(res.data!['shift'] as Map<String, dynamic>);
  });

  /// Managers: clock out a shift someone forgot to end.
  Future<Shift> end(String id, {DateTime? at}) => _call(() async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/shifts/$id/end',
      data: {if (at != null) 'at': at.toUtc().toIso8601String()},
    );
    return Shift.fromJson(res.data!['shift'] as Map<String, dynamic>);
  });

  /// Managers: everyone's hours in [range].
  Future<HoursReport> report(DayRange range) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>('/shifts', queryParameters: range.toQuery());
    return HoursReport.fromJson(res.data!);
  });
}

/// Managers: weekly and monthly reports.
class PeriodReportsApi {
  const PeriodReportsApi(this._dio);

  final Dio _dio;

  Future<PeriodReport> get(DayRange range) => _call(() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/reports/period',
      queryParameters: {...range.toQuery(), 'utc_offset': range.from.timeZoneOffset.inMinutes},
    );
    return PeriodReport.fromJson(range, res.data!);
  });
}

Future<T> _call<T>(Future<T> Function() fn) async {
  try {
    return await fn();
  } on DioException catch (e) {
    throw ApiException.fromDio(e);
  }
}
