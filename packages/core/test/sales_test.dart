import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  late SessionStore sessions;
  late AuthApi auth;
  late ProductsApi products;
  late SalesApi sales;
  late ReportsApi reports;

  setUp(() {
    final demo = DemoBackend(latency: Duration.zero);
    sessions = SessionStore(InMemoryTokenStorage());
    final client = ApiClient(
      baseUrl: 'http://demo',
      sessions: sessions,
      dio: Dio()..httpClientAdapter = demo,
      plainDio: Dio()..httpClientAdapter = demo,
    );
    auth = AuthApi(client.dio);
    products = ProductsApi(client.dio);
    sales = SalesApi(client.dio);
    reports = ReportsApi(client.dio);
  });

  Future<void> signIn(String email) async => sessions.save(await auth.login(email, 'x'));

  test('a sale takes stock off, applies the discount and gives change', () async {
    await signIn('cashier@shop.com');
    final milk = (await products.byBarcode('6161100110012'))!;
    final draft = SaleDraft(
      clientSaleId: const Uuid().v4(),
      items: [SaleLineDraft(milk.id, 2)],
      discountCents: 1000,
      payments: const [Payment(method: PaymentMethod.cash, amountCents: 20000)],
    );
    final sale = await sales.create(draft);
    expect(sale.totalCents, 12000);
    expect(sale.changeCents, 8000);
    expect(sale.stockAfter.single.qty, 34);
    expect((await products.get(milk.id)).stockQty, 34);

    final again = await sales.create(draft);
    expect(again.duplicate, isTrue);
    expect((await products.get(milk.id)).stockQty, 34, reason: 'a retry must not sell twice');

    final today = await sales.summary(DayRange.today());
    expect(today.saleCount, 1, reason: 'cashiers only see their own sales');
    expect(today.totalCents, 12000);
    expect(today.discountCents, 1000);
    expect(today.costCents, isNull, reason: 'cashiers do not see cost');
  });

  test('payments must cover the total', () async {
    await signIn('cashier@shop.com');
    final milk = (await products.byBarcode('6161100110012'))!;
    await expectLater(
      sales.create(
        SaleDraft(
          clientSaleId: const Uuid().v4(),
          items: [SaleLineDraft(milk.id, 1)],
          payments: const [Payment(method: PaymentMethod.card, amountCents: 100)],
        ),
      ),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 400)),
    );
  });

  test('typing the first letters finds a product first', () async {
    await signIn('cashier@shop.com');
    expect((await products.list(query: 'sug')).first.name, 'Sugar 1kg');
  });

  test('managers get reports with history; cashiers do not', () async {
    await signIn('manager@shop.com');
    final days = await reports.daily(days: 14);
    expect(days, hasLength(14));
    expect(days.where((d) => d.saleCount > 0).length, greaterThanOrEqualTo(12));
    expect((await reports.stockValue()).costCents, greaterThan(0));
    final forecast = await reports.forecast();
    expect(forecast.first.daysLeft, isNotNull);
    expect(
      await reports.topProducts(DayRange(DateTime.now().subtract(const Duration(days: 14)), DateTime.now())),
      hasLength(5),
    );

    await signIn('cashier@shop.com');
    await expectLater(reports.stockValue(), throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 403)));
  });

  test('sales split by hour, cashier and location, and filter by location', () async {
    await signIn('owner@shop.com');
    final week = DayRange(DateTime.now().subtract(const Duration(days: 7)), DateTime.now());
    final all = await sales.summary(week);

    final hours = await reports.hourly(week);
    expect(hours.map((h) => h.hour), List.generate(24, (i) => i));
    expect(hours.fold<int>(0, (a, h) => a + h.totalCents), all.totalCents);
    expect(hours.take(8).every((h) => h.saleCount == 0), isTrue, reason: 'the demo shop opens at 8');

    final byLocation = await reports.byLocation(week);
    expect(byLocation.map((g) => g.name), containsAll(['Main Store', 'Market Kiosk']));
    expect(byLocation.fold<int>(0, (a, g) => a + g.totalCents), all.totalCents);
    expect(byLocation.first.totalCents, greaterThanOrEqualTo(byLocation.last.totalCents));

    final byCashier = await reports.byCashier(week);
    expect(byCashier.map((g) => g.name), containsAll(['Grace (Cashier)', 'Amina (Manager)']));
    expect(byCashier.fold<int>(0, (a, g) => a + g.saleCount), all.saleCount);

    final kiosk = byLocation.singleWhere((g) => g.name == 'Market Kiosk');
    final atKiosk = await sales.summary(week, locationId: kiosk.id);
    expect(atKiosk.totalCents, kiosk.totalCents);
    expect(atKiosk.saleCount, lessThan(all.saleCount));
    expect((await reports.byCashier(week, locationId: kiosk.id)).map((g) => g.name), ['Grace (Cashier)']);
    final kioskDays = await reports.daily(days: 14, locationId: kiosk.id);
    expect(kioskDays.fold<int>(0, (a, d) => a + d.saleCount), lessThan(all.saleCount * 2));
    expect(kioskDays.any((d) => d.saleCount > 0), isTrue);
  });
}
