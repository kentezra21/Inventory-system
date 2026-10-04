import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/sale/cart.dart';
import 'package:pos_app/main.dart';

/// Drives the till against the in-memory demo backend at desktop and phone
/// sizes, in light and dark mode, so layout overflows fail the test.
void main() {
  Future<ProviderContainer> pumpApp(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final demo = DemoBackend(latency: Duration.zero);
    final container = ProviderContainer(
      overrides: [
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
    addTearDown(container.dispose);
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

        await tester.tap(find.byIcon(Icons.receipt_long_outlined));
        await settle(tester);
        expect(find.text('End of day'), findsOneWidget);
        expect(find.text('364.50'), findsWidgets);
        expect(find.text('40.50'), findsOneWidget);
      });
    }
  }
}

Future<void> settle(WidgetTester tester) async {
  // Let the demo backend's futures resolve, then settle the frame.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}
