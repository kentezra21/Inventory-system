import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late SessionStore sessions;
  late AuthApi auth;
  late ProductsApi products;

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
  });

  Future<void> signIn(String email) async => sessions.save(await auth.login(email, 'x'));

  test('email picks the role', () async {
    expect((await auth.login('cashier@shop.com', 'x')).user.role, Role.cashier);
    expect((await auth.login('clerk@shop.com', 'x')).user.role, Role.stockClerk);
    expect((await auth.login('me@shop.com', 'x')).user.role, Role.owner);
  });

  test('sample barcodes resolve; created products are scannable', () async {
    await signIn('owner@shop.com');
    final first = DemoBackend.sampleBarcodes.first;
    expect(await products.byBarcode(first), isNotNull);
    expect(await products.byBarcode('0000000000000'), isNull);

    await products.create(const ProductDraft(sku: 'NEW-1', name: 'New thing', priceCents: 100, barcodes: ['123456789']));
    expect((await products.byBarcode('123456789'))?.name, 'New thing');

    await expectLater(
      products.create(const ProductDraft(sku: 'NEW-2', name: 'Dup', priceCents: 1, barcodes: ['123456789'])),
      throwsA(isA<ApiException>().having((e) => e.isConflict, 'isConflict', true)),
    );
  });

  test('cashiers cannot create products', () async {
    await signIn('cashier@shop.com');
    await expectLater(
      products.create(const ProductDraft(sku: 'X', name: 'X', priceCents: 1)),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 403)),
    );
  });

  test('search matches name', () async {
    await signIn('owner@shop.com');
    final found = await products.list(query: 'milk');
    expect(found.map((p) => p.sku), contains('MILK-500'));
  });
}
