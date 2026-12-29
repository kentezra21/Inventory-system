import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('quantities', () {
    test('formatQty trims trailing zeros and groups thousands', () {
      expect(formatQty(12), '12');
      expect(formatQty(2.5), '2.5');
      expect(formatQty(0.125), '0.125');
      expect(formatQty(1234.5), '1,234.5');
      expect(formatQty(100), '100');
      expect(formatQty(-3), '-3');
      expect(formatQty(0), '0');
    });

    test('parseQty accepts up to 3 decimals', () {
      expect(parseQty('12'), 12);
      expect(parseQty(' 1,250.5 '), 1250.5);
      expect(parseQty('-2'), -2);
      expect(parseQty('0.125'), 0.125);
      expect(parseQty('1.2345'), isNull);
      expect(parseQty('abc'), isNull);
      expect(parseQty(''), isNull);
    });

    test('stock status', () {
      expect(stockStatusOf(0, 5), StockStatus.out);
      expect(stockStatusOf(5, 5), StockStatus.low);
      expect(stockStatusOf(6, 5), StockStatus.inStock);
      expect(stockStatusOf(1, 0), StockStatus.inStock);
    });
  });

  group('demo backend stock', () {
    late SessionStore sessions;
    late AuthApi auth;
    late ProductsApi products;
    late InventoryApi inventory;

    setUp(() async {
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
      inventory = InventoryApi(client.dio);
    });

    Future<void> signIn(String email) async => sessions.save(await auth.login(email, 'x'));

    test('seeded levels include low and out-of-stock products', () async {
      await signIn('clerk@shop.com');
      final all = await inventory.levels();
      expect(all.summary.tracked, 16, reason: '12 shop items and 4 hardware items sold by a measure');
      expect(all.summary.out, 1);
      expect(all.summary.low, greaterThanOrEqualTo(2));
      final low = await inventory.levels(filter: StockFilter.low);
      expect(low.items.map((l) => l.status), everyElement(isNot(StockStatus.inStock)));
    });

    test('receive, count and history', () async {
      await signIn('clerk@shop.com');
      final milk = (await products.byBarcode('6161100110012'))!;
      expect(milk.stockQty, 36);

      final received = await inventory.receive({milk.id: 12}, note: 'PO-7');
      expect(received.single.qtyAfter, 48);

      final counted = await inventory.adjust([StockAdjustment.counted(milk.id, 45)], note: 'Stock-take');
      expect(counted.single.delta, -3);
      expect((await products.get(milk.id)).stockQty, 45);

      final history = await inventory.movements(productId: milk.id);
      expect(history.map((m) => m.type), [MovementType.adjust, MovementType.receive, MovementType.receive]);
      expect(history.first.userName, 'Brian (Stock)');
    });

    test('a batch that would go negative changes nothing', () async {
      await signIn('manager@shop.com');
      final milk = (await products.byBarcode('6161100110012'))!;
      final oil = (await products.byBarcode('6161100440019'))!;
      await expectLater(
        inventory.adjust([StockAdjustment.delta(milk.id, -1), StockAdjustment.delta(oil.id, -100)]),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 400)),
      );
      expect((await products.get(milk.id)).stockQty, 36);
    });

    test('cashiers cannot record movements', () async {
      await signIn('cashier@shop.com');
      final milk = (await products.byBarcode('6161100110012'))!;
      await expectLater(
        inventory.receive({milk.id: 1}),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 403)),
      );
    });
  });
}
