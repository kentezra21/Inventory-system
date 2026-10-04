import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_app/features/alerts/stock_alerts.dart';
import 'package:inventory_app/features/alerts/system_notifier.dart';
import 'package:inventory_app/main.dart';
import 'package:inventory_app/router.dart';

/// Renders every screen against the in-memory demo backend at desktop and
/// phone sizes, in light and dark mode, so layout overflows fail the test.
void main() {
  late _RecordingNotifier notifications;
  setUp(() => notifications = _RecordingNotifier());

  Future<ProviderContainer> pumpApp(WidgetTester tester, Size size, {String email = 'owner@shop.com'}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final demo = DemoBackend(latency: Duration.zero);
    final container = ProviderContainer(
      overrides: [
        tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        systemNotifierProvider.overrideWithValue(notifications),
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
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const InventoryApp()));
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> signIn(WidgetTester tester, ProviderContainer c, String email) async {
    await tester.runAsync(() => c.read(authControllerProvider.notifier).login(email, 'x'));
    await tester.pumpAndSettle();
  }

  Future<void> visit(WidgetTester tester, ProviderContainer c, String location) async {
    c.read(routerProvider).go(location);
    // Let the demo backend's futures resolve, then settle the frame.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }

  for (final (name, size) in [('desktop', const Size(1440, 900)), ('phone', const Size(390, 844))]) {
    for (final brightness in Brightness.values) {
      testWidgets('all screens render on $name (${brightness.name})', (tester) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final c = await pumpApp(tester, size);

        expect(find.text('Sign in'), findsOneWidget);

        await signIn(tester, c, 'owner@shop.com');
        expect(find.textContaining('Good'), findsOneWidget);
        await visit(tester, c, '/dashboard');
        expect(find.text('Sales, last 14 days'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Needs attention'), 300, scrollable: find.byType(Scrollable).first);
        expect(find.text('Needs attention'), findsOneWidget);

        await visit(tester, c, '/products');
        await tester.scrollUntilVisible(find.text('Fresh Milk 500ml'), 300, scrollable: find.byType(Scrollable).first);
        expect(find.text('Fresh Milk 500ml'), findsOneWidget);

        await visit(tester, c, '/products/demo-p1');
        expect(find.text('Recent movements'.toUpperCase()), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Barcodes'), 300, scrollable: find.byType(Scrollable).first);
        expect(find.text('Barcodes'), findsOneWidget);

        await visit(tester, c, '/scan');
        expect(find.text('Ready to scan'), findsOneWidget);

        await visit(tester, c, '/stock');
        expect(find.text('Tracked products'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Bar Soap 175g'), 300, scrollable: find.byType(Scrollable).first);
        expect(find.text('Out of stock'), findsWidgets);

        await visit(tester, c, '/stock/activity');
        expect(find.text('Activity'), findsWidgets);

        await visit(tester, c, '/stock/receive');
        expect(find.text('Scan the first item'), findsOneWidget);

        await visit(tester, c, '/products/new?barcode=123');
        expect(find.text('New product'), findsOneWidget);

        final product = await tester.runAsync(() => c.read(productsApiProvider).get('demo-p1'));
        c.read(routerProvider).push('/products/demo-p1/edit', extra: product);
        await tester.pumpAndSettle();
        expect(find.text('Save changes'), findsOneWidget);
      });
    }
  }

  testWidgets('stock clerks get products and scan, but no dashboard', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'clerk@shop.com');
    expect(c.read(routerProvider).state.matchedLocation, '/scan');
    expect(find.text('Dashboard'), findsNothing);
    expect(find.text('Products'), findsOneWidget);
    await visit(tester, c, '/dashboard');
    expect(c.read(routerProvider).state.matchedLocation, '/scan');
  });

  testWidgets('scanning a known and an unknown barcode', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'owner@shop.com');
    await visit(tester, c, '/scan');

    Future<void> scan(String code) async {
      await tester.enterText(find.byType(TextField).first, code);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }

    await scan(DemoBackend.sampleBarcodes.first);
    expect(find.text('Fresh Milk 500ml'), findsOneWidget);
    expect(find.text('Open product'), findsOneWidget);

    await scan('0000000000000');
    expect(find.text('New barcode'), findsOneWidget);
    expect(find.text('Create product'), findsOneWidget);
    expect(find.text('RECENT SCANS'), findsOneWidget);
  });

  testWidgets('receiving a delivery by scanning', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'clerk@shop.com');
    await visit(tester, c, '/stock/receive');

    Future<void> scan(String code) async {
      await tester.enterText(find.byType(TextField).first, code);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }

    const milk = '6161100110012', sugar = '6161100220011';
    await scan(milk);
    await scan(milk);
    await scan(sugar);
    expect(find.text('2 products · 3 units'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Receive stock'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    final api = c.read(productsApiProvider);
    final milkNow = await tester.runAsync(() => api.byBarcode(milk));
    final sugarNow = await tester.runAsync(() => api.byBarcode(sugar));
    expect(milkNow!.stockQty, 38);
    expect(sugarNow!.stockQty, 41);
    expect(find.textContaining('Received 3 units'), findsOneWidget);
  });

  testWidgets('counting stock from the product page', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/products/demo-p1');

    await tester.tap(find.widgetWithText(OutlinedButton, 'Count'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Counted on the shelf'), '30');
    await tester.pumpAndSettle();
    expect(find.text('30'), findsWidgets); // the 36 → 30 preview
    await tester.tap(find.widgetWithText(FilledButton, 'Save count'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    final milk = await tester.runAsync(() => c.read(productsApiProvider).get('demo-p1'));
    expect(milk!.stockQty, 30);
    expect(find.text('Adjusted · Stock count'), findsOneWidget);
  });

  testWidgets('managers are told when stock is low', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'manager@shop.com');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    // The first check summarises what's already low, as a snackbar and a phone notification.
    expect(find.text('Low stock'), findsWidgets);
    expect(notifications.shown.single.$2, 'Low stock');
    expect(find.widgetWithText(StatusPill, '3'), findsOneWidget, reason: 'Stock menu badge');

    // A sale that takes Fresh Milk below its reorder level triggers a new alert.
    final milk = await tester.runAsync(() => c.read(productsApiProvider).byBarcode('6161100110012'));
    await tester.runAsync(() => c.read(inventoryApiProvider).adjust([StockAdjustment.counted(milk!.id, 5)]));
    final alerts = await tester.runAsync(() => c.read(stockAlertsProvider.notifier).check());
    expect(alerts!.single, isA<NewlyLow>().having((a) => a.level.name, 'name', 'Fresh Milk 500ml'));
  });

  testWidgets('clerks are not sent stock alerts', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'clerk@shop.com');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(notifications.shown, isEmpty);
  });
}

class _RecordingNotifier implements SystemNotifier {
  final shown = <(int, String, String)>[];

  @override
  Future<void> show(int id, String title, String body) async => shown.add((id, title, body));
}
