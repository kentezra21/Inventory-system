import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  late DemoBackend demo;
  late ApiClient client;
  late SessionStore sessions;

  Future<void> signIn(String email, {String? plan}) async {
    demo = DemoBackend(latency: Duration.zero, plan: plan);
    sessions = SessionStore(InMemoryTokenStorage());
    client = ApiClient(
      baseUrl: 'http://demo',
      sessions: sessions,
      dio: Dio()..httpClientAdapter = demo,
      plainDio: Dio()..httpClientAdapter = demo,
      deviceId: () => 'device-pro-1',
    );
    await sessions.save(await AuthApi(client.dio).login(email, 'x'));
  }

  Sale sale({required List<SaleItem> items, int discount = 0, required int tax}) => Sale(
    id: 's',
    clientSaleId: 'c',
    receiptNo: 1,
    locationId: 'l',
    cashierId: 'u',
    cashierName: 'Grace',
    subtotalCents: 0,
    taxCents: tax,
    discountCents: discount,
    totalCents: items.fold<int>(0, (a, i) => a + i.lineTotalCents) - discount,
    status: 'completed',
    needsReview: false,
    createdAt: DateTime(2026, 10, 6),
    itemCount: 1,
    items: items,
  );

  SaleItem line(int cents, int bp) =>
      SaleItem(productId: 'p$cents', name: 'Item', qty: 1, unitPriceCents: cents, taxRateBp: bp, lineTotalCents: cents);

  test('VAT is shown as included, split by rate, adding up to the receipt', () {
    // 116.00 at 16% includes 16.00 VAT; 50.00 is VAT exempt.
    final vat = vatBreakdown(sale(items: [line(11600, 1600), line(5000, 0)], tax: 1600));
    expect(vat.map((v) => (v.rateLabel, v.taxCents, v.salesCents)), [('16%', 1600, 11600), ('0%', 0, 5000)]);

    // A discount is shared across lines; the taxed total still matches the server's.
    final discounted = vatBreakdown(sale(items: [line(11600, 1600), line(5000, 0)], discount: 1660, tax: 1440));
    expect(discounted.where((v) => v.rateBp > 0).single.taxCents, 1440);
  });

  test('stock entry needs capture mode; expiry dates are Pro', () async {
    await signIn('manager@shop.com', plan: 'pro');
    final inventory = InventoryApi(client.dio);
    final milk = (await ProductsApi(client.dio).byBarcode('6161100110012'))!;
    expect((await inventory.captureMode()).on, isFalse);
    await expectLater(
      inventory.receive({milk.id: 5}),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'capture_mode_off')),
    );
    final on = await inventory.setCaptureMode(true, hours: 4);
    expect(on.on, isTrue);
    expect(on.until, isNotNull);
    expect(on.changedBy, 'Amina (Manager)');

    // Claim the scanning slot, then receive a dated delivery.
    await LicenseApi(client.dio).claimThisDevice('Office PC');
    final soon = DateTime.now().add(const Duration(days: 3));
    final moved = await inventory.receive({milk.id: 6}, expiry: {milk.id: soon});
    expect(moved.single.expiryDate, dateOnly(soon));
    final expiring = await InsightsApi(client.dio).expiring(days: 30);
    expect(expiring, isNotEmpty);
    expect(expiring.first.daysLeft, lessThanOrEqualTo(expiring.last.daysLeft));

    await signIn('manager@shop.com', plan: 'basic');
    await InventoryApi(client.dio).setCaptureMode(true);
    await expectLater(
      InsightsApi(client.dio).expiring(),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'plan_feature')),
    );
  });

  test('Pro reports: staff, customers, products and deliveries', () async {
    await signIn('owner@shop.com');
    final insights = InsightsApi(client.dio);
    final month = DayRange(DateTime.now().subtract(const Duration(days: 30)), DateTime.now());

    final staff = await insights.staff(month);
    expect(staff.map((s) => s.name), containsAll(['Grace (Cashier)', 'Amina (Manager)']));
    expect(staff.first.totalCents, greaterThanOrEqualTo(staff.last.totalCents));
    expect(staff.first.daily, isNotEmpty);

    final (customers, summary) = await insights.customers(month);
    expect(customers.map((c) => c.name), containsAll(['Wanjiku', 'Otieno']));
    expect(summary.identifiedSales, lessThan(summary.allSales));

    final products = await insights.products(days: 30);
    expect(products.where((p) => p.pace == Pace.fast), isNotEmpty);
    expect(products.first.perDay, greaterThanOrEqualTo(products.last.perDay));
    final deliveries = await insights.deliveries(products.first.id);
    expect(deliveries, isNotEmpty);
  });

  test('receipts: customers, search, copies, and the archive is Pro', () async {
    await signIn('cashier@shop.com');
    final sales = SalesApi(client.dio);
    final milk = (await ProductsApi(client.dio).byBarcode('6161100110012'))!;
    final made = await sales.create(
      SaleDraft(
        clientSaleId: const Uuid().v4(),
        items: [SaleLineDraft(milk.id, 1)],
        payments: [Payment(method: PaymentMethod.cash, amountCents: milk.priceCents)],
        customerName: 'Njeri',
        customerPhone: '0700 123 456',
      ),
    );
    expect(made.customerPhone, '0700123456');
    final found = await sales.search(DayRange.today(), q: '0700 123');
    expect(found.single.id, made.id);
    expect((await sales.search(DayRange.today(), q: '#${made.receiptNo}')).single.customerName, 'Njeri');
    final copies = await sales.recordCopy(made.id, reason: 'Customer lost it');
    expect(copies.single.reason, 'Customer lost it');

    await signIn('manager@shop.com', plan: 'basic');
    final old = DayRange(DateTime.now().subtract(const Duration(days: 30)), DateTime.now());
    await expectLater(
      SalesApi(client.dio).search(old),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'plan_feature')),
    );
    expect(await SalesApi(client.dio).search(DayRange.today()), isA<List<Sale>>());
  });
}
