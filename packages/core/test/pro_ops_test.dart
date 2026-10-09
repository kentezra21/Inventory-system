import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

Dio _as(DemoBackend demo, String role) =>
    Dio(BaseOptions(baseUrl: 'http://demo', headers: {'Authorization': 'Bearer demo.$role'}))..httpClientAdapter = demo;

void main() {
  test('a credit sale goes from unpaid to partly paid to paid', () async {
    final demo = DemoBackend(latency: Duration.zero);
    final till = _as(demo, 'cashier');
    final products = await ProductsApi(till).list();
    final p = products.first;
    final sale = await SalesApi(till).create(
      SaleDraft(
        clientSaleId: 'credit-test',
        items: [SaleLineDraft(p.id, 2)],
        payments: [Payment(method: PaymentMethod.credit, amountCents: p.priceCents * 2)],
        customerName: 'Mary',
        customerPhone: '0700111222',
      ),
    );
    expect(sale.paymentStatus, PaymentStatus.unpaid);
    expect(sale.balanceCents, p.priceCents * 2);

    final credit = CreditApi(till);
    final open = await credit.list(q: 'Mary');
    expect(open.items.single.id, sale.id);
    expect(open.totals.outstandingCents, greaterThanOrEqualTo(sale.balanceCents));

    final part = await credit.pay(sale.id, method: PaymentMethod.cash, amountCents: p.priceCents);
    expect(part.paymentStatus, PaymentStatus.partial);
    expect(part.creditPayments.single.receivedBy, isNotEmpty);
    await expectLater(
      credit.pay(sale.id, method: PaymentMethod.cash, amountCents: p.priceCents * 5),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'more_than_owed')),
    );
    final paid = await credit.pay(sale.id, method: PaymentMethod.mobile, amountCents: p.priceCents);
    expect(paid.paymentStatus, PaymentStatus.paid);
    expect((await credit.list(filter: CreditFilter.paid, q: 'Mary')).items, hasLength(1));

    // The receipt shows what's left to pay.
    final lines = layoutReceipt(paid, const ReceiptHeader(shopName: 'Shop')).map((l) => l.text).join('\n');
    expect(lines, contains('On credit'));
    expect(lines, contains('PAID IN FULL'));
  });

  test('credit needs Pro and the customer', () async {
    final basic = DemoBackend(latency: Duration.zero, plan: 'basic');
    await expectLater(
      CreditApi(_as(basic, 'cashier')).list(),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'plan_feature')),
    );
    final demo = DemoBackend(latency: Duration.zero);
    final till = _as(demo, 'cashier');
    final p = (await ProductsApi(till).list()).first;
    await expectLater(
      SalesApi(till).create(
        SaleDraft(
          clientSaleId: 'no-customer',
          items: [SaleLineDraft(p.id, 1)],
          payments: [Payment(method: PaymentMethod.credit, amountCents: p.priceCents)],
        ),
      ),
      throwsA(isA<ApiException>()),
    );
  });

  test('a weekly report covers every day, with credit given and collected', () async {
    final demo = DemoBackend(latency: Duration.zero);
    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1 + 7));
    final report = await PeriodReportsApi(
      _as(demo, 'manager'),
    ).get(DayRange(monday, monday.add(const Duration(days: 7))));
    expect(report.days, hasLength(7));
    expect(report.summary.saleCount, report.days.fold<int>(0, (a, d) => a + d.saleCount));
    expect(report.credit.outstandingCents, greaterThan(0), reason: 'the demo has customers owing');
  });

  test('worker hours: clock in, clock out, and the manager sees the hours', () async {
    final demo = DemoBackend(latency: Duration.zero);
    final me = ShiftsApi(_as(demo, 'cashier'));
    expect(await me.mine(), isNull);
    final open = await me.clockIn();
    expect(open.open, isTrue);
    await expectLater(me.clockIn(), throwsA(isA<ApiException>()));
    expect((await me.mine())?.id, open.id);
    final done = await me.clockOut();
    expect(done.open, isFalse);

    final now = DateTime.now();
    final report = await ShiftsApi(
      _as(demo, 'manager'),
    ).report(DayRange(now.subtract(const Duration(days: 1)), now.add(const Duration(minutes: 1))));
    expect(report.people.single.shifts, 1);
    expect(report.shifts.single.id, open.id);
  });
}
