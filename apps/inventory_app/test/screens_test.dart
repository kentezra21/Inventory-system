import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_app/main.dart';
import 'package:inventory_app/router.dart';

/// Renders every screen against the in-memory demo backend at desktop and
/// phone sizes, in light and dark mode, so layout overflows fail the test.
void main() {
  Future<ProviderContainer> pumpApp(WidgetTester tester, Size size, {String email = 'owner@shop.com'}) async {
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
        expect(find.text('Needs attention'), findsOneWidget);

        await visit(tester, c, '/products');
        await tester.scrollUntilVisible(find.text('Fresh Milk 500ml'), 300, scrollable: find.byType(Scrollable).first);
        expect(find.text('Fresh Milk 500ml'), findsOneWidget);

        await visit(tester, c, '/products/demo-p1');
        expect(find.text('Barcodes'), findsOneWidget);

        await visit(tester, c, '/scan');
        expect(find.text('Ready to scan'), findsOneWidget);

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
}
