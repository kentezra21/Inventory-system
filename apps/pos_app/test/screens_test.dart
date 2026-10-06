import 'dart:async';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/data/local_db.dart';
import 'package:pos_app/data/sync.dart';
import 'package:pos_app/features/sale/cart.dart';
import 'package:pos_app/main.dart';

/// Drives the till against the in-memory demo backend at desktop and phone
/// sizes, in light and dark mode, so layout overflows fail the test.
void main() {
  late _Network network;
  late LocalDb db;

  late DemoBackend backend;

  Future<ProviderContainer> pumpApp(WidgetTester tester, Size size, {String? plan, String billing = 'active'}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    backend = DemoBackend(latency: Duration.zero, plan: plan, billing: billing);
    network = _Network(backend);
    final demo = network;
    // Synchronous stream closing keeps drift from leaving timers behind.
    db = LocalDb(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    final container = ProviderContainer(
      overrides: [
        localDbProvider.overrideWithValue(db),
        connectivityProvider.overrideWith((ref) => network.connected.stream),
        tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        apiClientProvider.overrideWith(
          (ref) => ApiClient(
            baseUrl: 'http://demo',
            sessions: ref.watch(sessionStoreProvider),
            dio: Dio()..httpClientAdapter = demo,
            plainDio: Dio()..httpClientAdapter = demo,
          ),
        ),
      ],
    );
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const PosApp()));
    await tester.pumpAndSettle();
    await tester.runAsync(() => container.read(authControllerProvider.notifier).login('cashier@shop.com', 'x'));
    await settle(tester);
    return container;
  }

  Future<void> scan(WidgetTester tester, String code) async {
    await tester.enterText(find.byType(TextField).first, code);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
  }

  for (final (name, size) in [('desktop', const Size(1440, 900)), ('phone', const Size(390, 844))]) {
    for (final brightness in Brightness.values) {
      testWidgets('selling on $name (${brightness.name})', (tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final c = await pumpApp(tester, size);
        expect(find.text('No items yet'), findsOneWidget);

        final milk = DemoBackend.sampleBarcodes.first;
        await scan(tester, milk);
        await scan(tester, milk);
        await scan(tester, '0000000000000');
        expect(find.text('Unknown barcode 0000000000000'), findsOneWidget);

        if (name == 'desktop') {
          await tester.tap(find.text('Bar Soap 175g'));
        } else {
          await tester.tap(find.text('Add item'));
          await settle(tester);
          await tester.tap(find.text('Bar Soap 175g'));
        }
        await settle(tester);

        final lines = c.read(cartProvider);
        expect(lines.map((l) => (l.product.sku, l.qty)), [('MILK-500', 2), ('SOAP-175', 1)]);
        expect(find.text('Charge ${formatCents(cartTotalCents(lines))}'), findsOneWidget);

        // Typing the first letters of a name adds the only match.
        await scan(tester, 'sug');
        expect(c.read(cartProvider).map((l) => l.product.sku), contains('SUGAR-1KG'));

        // Checkout with 10% off, paid in exact cash: 405.00 − 40.50.
        await tester.tap(find.textContaining('Charge'));
        await settle(tester);
        await tester.tap(find.text('Percent'));
        await settle(tester);
        await tester.enterText(find.widgetWithText(TextField, 'Discount %'), '10');
        await settle(tester);
        await tester.tap(find.text('Exact'));
        await settle(tester);
        await tester.tap(find.textContaining('Complete'));
        await settle(tester);
        expect(find.text('Sale complete'), findsOneWidget);
        expect(find.text('364.50'), findsWidgets);
        await tester.tap(find.text('New sale'));
        await settle(tester);
        expect(find.text('No items yet'), findsOneWidget);

        final milkNow = await tester.runAsync(() => c.read(productsApiProvider).byBarcode(milk));
        expect(milkNow!.stockQty, 34, reason: 'the sale took 2 milk off stock');
        expect(c.read(outboxProvider).value, isEmpty, reason: 'the sale uploaded straight away');

        await tester.tap(find.byIcon(Icons.receipt_long_outlined));
        await settle(tester);
        expect(find.text('End of day'), findsOneWidget);
        expect(find.text('364.50'), findsWidgets);
        expect(find.text('40.50'), findsOneWidget);
        await done(tester, c);
      });
    }
  }

  testWidgets('a sale with a customer; the receipt shows VAT as included', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await scan(tester, '6161100110012'); // milk: VAT exempt
    await scan(tester, '6161100220011'); // sugar: 16%
    await tester.tap(find.textContaining('Charge'));
    await settle(tester);
    await tester.tap(find.text('Add customer (optional)'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Customer phone'), '0712 345 678');
    await tester.enterText(find.widgetWithText(TextField, 'Name (optional)'), 'Njeri');
    await tester.tap(find.text('Exact'));
    await settle(tester);
    await tester.tap(find.textContaining('Complete'));
    await settle(tester);
    expect(find.text('Sale complete'), findsOneWidget);
    expect(find.text('Customer: Njeri · 0712345678'), findsOneWidget);
    // 185.00 sugar includes 25.52 VAT at 16%; milk is exempt.
    expect(find.text('VAT 16% included'), findsOneWidget);
    expect(find.text('25.52'), findsOneWidget);
    expect(find.text('VAT exempt items'), findsOneWidget);
    await done(tester, c);
  });

  testWidgets('an expired subscription locks the till', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), plan: 'basic', billing: 'locked');
    expect(find.text('Subscription expired'), findsOneWidget);
    expect(find.textContaining('The till is locked'), findsOneWidget);
    await tester.tap(find.text('Contact support'));
    await tester.pumpAndSettle();
    expect(find.text('Call or WhatsApp 0712 345 678'), findsOneWidget);
    await done(tester, c);
  });

  testWidgets('selling offline saves the sale and uploads it later', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    final milk = DemoBackend.sampleBarcodes.first;

    network.up = false;
    await scan(tester, milk);
    expect(c.read(cartProvider).single.product.sku, 'MILK-500', reason: 'scans resolve from the local catalog');

    await tester.tap(find.textContaining('Charge'));
    await settle(tester);
    await tester.tap(find.textContaining('Complete'));
    await settle(tester);
    expect(find.text('Receipt (not uploaded yet)'), findsOneWidget);
    await tester.tap(find.text('New sale'));
    await settle(tester);
    expect(c.read(outboxProvider).value, hasLength(1));
    expect(find.text('Offline · 1 to send'), findsOneWidget);

    // Back online: the waiting sale uploads and the badge clears.
    network.up = true; // reconnecting starts a sync
    for (var i = 0; i < 5; i++) {
      await settle(tester);
    }
    expect(c.read(outboxProvider).value, isEmpty);
    expect(find.text('Online'), findsOneWidget);
    final milkNow = await tester.runAsync(() => c.read(productsApiProvider).byBarcode(milk));
    expect(milkNow!.stockQty, 35, reason: 'the uploaded sale took 1 milk off stock');
    await done(tester, c);
  });
}

/// Unmounts the app and disposes the providers, which stops the sync timers;
/// the test fails if timers are still pending when its body ends.
Future<void> done(WidgetTester tester, ProviderContainer c) async {
  await tester.pumpWidget(const SizedBox());
  final db = c.read(localDbProvider);
  c.dispose();
  await tester.runAsync(db.close);
}

Future<void> settle(WidgetTester tester) async {
  // Let the demo backend's futures resolve, then settle the frame.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

/// Wraps the demo backend with a switch that makes every request fail like
/// a dropped connection.
class _Network implements HttpClientAdapter {
  _Network(this._inner);

  final DemoBackend _inner;
  final connected = StreamController<bool>.broadcast();
  bool _up = true;

  bool get up => _up;
  set up(bool value) {
    _up = value;
    connected.add(value);
  }

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    if (!_up) throw DioException.connectionError(requestOptions: options, reason: 'offline');
    return _inner.fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}
