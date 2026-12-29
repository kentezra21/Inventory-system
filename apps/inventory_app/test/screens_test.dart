import 'dart:async';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:fl_chart/fl_chart.dart';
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
  late _ScriptedEvents events;
  setUp(() {
    notifications = _RecordingNotifier();
    events = _ScriptedEvents();
  });

  late DemoBackend demo;

  Future<ProviderContainer> pumpApp(
    WidgetTester tester,
    Size size, {
    String email = 'owner@shop.com',
    String? plan,
    String billing = 'active',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    demo = DemoBackend(latency: Duration.zero, plan: plan, billing: billing);
    final container = ProviderContainer(
      overrides: [
        tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        savedShopsStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        serverAddressStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        systemNotifierProvider.overrideWithValue(notifications),
        // A scripted stream: the real one holds timers open past the test.
        eventsApiProvider.overrideWithValue(events),
        apiClientProvider.overrideWith(
          (ref) => ApiClient(
            baseUrl: 'http://demo',
            sessions: ref.watch(sessionStoreProvider),
            dio: Dio()..httpClientAdapter = demo,
            plainDio: Dio()..httpClientAdapter = demo,
            deviceId: () => ref.read(deviceIdentityProvider).id,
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
        await tester.scrollUntilVisible(find.text('Sales by hour'), 300, scrollable: find.byType(Scrollable).first);
        expect(find.text('Sales by cashier'), findsOneWidget);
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
    expect(find.text('Add as a new product'), findsOneWidget);
    expect(find.text('RECENT SCANS'), findsOneWidget);
  });

  testWidgets('stock taking without a scanner: type part of a name', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/scan');
    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField).first, text);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }

    // The first letters, as one word: read as a barcode first, then searched.
    await type('mil');
    expect(find.text('1 product matches “mil”'), findsOneWidget);
    await tester.tap(find.text('Fresh Milk 500ml'));
    await tester.pumpAndSettle();
    expect(find.text('Update stock'), findsOneWidget, reason: 'picked: its card, to count it');

    // Words with spaces are searched too.
    await type('fresh milk');
    expect(find.text('1 product matches “fresh milk”'), findsOneWidget);
    expect(find.textContaining('Not here? Add “fresh milk”'), findsOneWidget);
  });

  testWidgets('stock taking: add a new product with a made barcode and its count', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 1000));
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/scan');
    await tester.enterText(find.byType(TextField).first, 'Galvanised bolt M8 x 50');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches'), findsOneWidget);

    await tester.tap(find.text('Add as a new product'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Galvanised bolt M8 x 50'), findsOneWidget, reason: 'the typed name');
    await tester.enterText(find.widgetWithText(TextField, 'Selling price'), '85');
    await tester.tap(find.text('Make one'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'On the shelf now'), '25');
    await tester.tap(find.widgetWithText(FilledButton, 'Add product'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    // Counting needs stock capture on: if it's off, the manager turns it on there.
    if (find.widgetWithText(FilledButton, 'Turn on').evaluate().isNotEmpty) {
      await tester.tap(find.widgetWithText(FilledButton, 'Turn on'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    expect(find.text('Galvanised bolt M8 x 50'), findsOneWidget);
    expect(find.text('Print label'), findsWidgets, reason: 'a made barcode needs a label');
    final found = await tester.runAsync(() => c.read(productsApiProvider).list(query: 'Galvanised bolt'));
    final bolt = found!.single;
    expect(bolt.stockQty, 25);
    expect(bolt.priceCents, 8500);
    expect(bolt.unit, 'pcs', reason: 'bolts are sold by the piece');
    expect(bolt.barcodes.single, startsWith('20'));
    expect(bolt.sku, startsWith('GAL-BOL-M8-'));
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

  testWidgets('the dashboard shows sales as they come in', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'owner@shop.com');
    await visit(tester, c, '/dashboard');
    await tester.scrollUntilVisible(find.text('Live sales'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Live'), findsOneWidget);
    expect(find.text('No sales yet today. They’ll appear here as they ring up.'), findsOneWidget);

    events.push(
      ServerEvent(ServerEvent.saleCreated, {
        'sale_id': 'live-1',
        'receipt_no': 4242,
        'cashier_name': 'Till Two',
        'total_cents': 23200,
        'item_count': 3,
        'offline': true,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Receipt #4242'), findsOneWidget);
    expect(find.text('3 items · Till Two'), findsOneWidget);
    expect(find.text('Synced'), findsOneWidget);

    // A dropped connection shows as reconnecting until the stream is back.
    events.drop();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Reconnecting…'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(seconds: 2)); // the first retry waits a second
    await tester.pumpAndSettle();
    expect(find.text('Live'), findsOneWidget);
    expect(events.connections, 2);
  });

  testWidgets('the dashboard filters by period and location', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'owner@shop.com');
    await visit(tester, c, '/dashboard');
    expect(find.text('Sales today'), findsOneWidget);
    expect(find.text('Revenue, today'), findsOneWidget);

    // Last week: both tills and both cashiers sold something.
    await tester.tap(find.widgetWithText(ChoiceChip, '7 days'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Sales, last 7 days'), findsOneWidget);
    expect(find.text('Revenue, the last 7 days'), findsOneWidget);
    expect(find.textContaining('A typical day across the last 7 days · busiest at'), findsOneWidget);
    expect(find.text('Grace (Cashier)'), findsOneWidget);
    expect(find.text('Amina (Manager)'), findsOneWidget);

    // Only the kiosk: the manager never works there.
    await tester.tap(find.text('All locations'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Market Kiosk'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Market Kiosk'), findsOneWidget); // the chip
    expect(find.text('Grace (Cashier)'), findsOneWidget);
    expect(find.text('Amina (Manager)'), findsNothing);

    final segment = find.widgetWithText(SegmentedButton<bool>, 'Location');
    await tester.ensureVisible(segment);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: segment, matching: find.text('Location')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Sales by location'), findsOneWidget);
    expect(find.text('Market Kiosk'), findsNWidgets(2)); // the chip and the only row
    expect(find.text('Main Store'), findsNothing);
  });

  testWidgets('Basic: the dashboard shows tables, and low stock does not notify the phone', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), plan: 'basic');
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/dashboard');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.text('Sales, last 14 days'), findsOneWidget);
    expect(find.byType(BarChart), findsNothing);
    expect(find.text('REVENUE'), findsWidgets, reason: 'tables instead of charts');
    expect(find.text('Charts: pay more to unlock'), findsWidgets);
    await tester.tap(find.text('Charts: pay more to unlock').first);
    await tester.pumpAndSettle();
    expect(find.text('Contact support to upgrade'), findsOneWidget);
    expect(find.text('Call or WhatsApp 0712 345 678'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // Low stock still shows in the app, but not as a phone notification.
    expect(find.text('Low stock'), findsWidgets);
    expect(notifications.shown, isEmpty);
  });

  testWidgets('only the owner can activate a new shop', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), plan: 'pro', billing: 'not_activated');
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/dashboard');
    expect(find.text('Activate NK Flow'), findsOneWidget);
    expect(find.textContaining('Ask the owner'), findsOneWidget, reason: 'only owners and admins activate');
    expect(find.widgetWithText(TextField, 'Sign-up code'), findsNothing);
  });

  testWidgets('the owner activates a new shop with the sign-up code', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), plan: 'pro', billing: 'not_activated');
    await signIn(tester, c, 'owner@shop.com');
    await visit(tester, c, '/dashboard');
    final field = find.widgetWithText(TextField, 'Sign-up code');
    await tester.enterText(field, 'aaaa aaaa aaaa');
    await tester.pumpAndSettle();
    expect(find.text('AAAA-AAAA-AAAA'), findsOneWidget, reason: 'the code is tidied as it is typed');
    await tester.tap(find.text('Activate'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.textContaining('isn’t right'), findsOneWidget);

    await tester.enterText(field, 'k7qm4xpt9hdw');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Activate'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Activate NK Flow'), findsNothing);
    expect(find.text('Sales, last 14 days'), findsOneWidget);
  });

  testWidgets('an expired subscription locks the dashboard; grace warns first', (tester) async {
    var c = await pumpApp(tester, const Size(1440, 900), plan: 'pro', billing: 'grace');
    await signIn(tester, c, 'owner@shop.com');
    await visit(tester, c, '/dashboard');
    expect(find.textContaining('Payment is overdue'), findsOneWidget);
    expect(find.text('Sales, last 14 days'), findsOneWidget);

    demo.billing = 'locked';
    await tester.runAsync(() => c.read(licenseProvider.notifier).refresh());
    await tester.pumpAndSettle();
    expect(find.text('Subscription expired'), findsOneWidget);
    expect(find.textContaining('The dashboard is locked'), findsOneWidget);

    // Paying unlocks it.
    demo.billing = 'active';
    await tester.tap(find.text('I’ve paid: check again'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Subscription expired'), findsNothing);
  });

  testWidgets('Basic: scanning needs a set-up device; a manager sets one up', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), plan: 'basic');
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/scan');
    expect(find.text('Type a barcode or name'), findsOneWidget);
    await tester.tap(find.byTooltip('Scanning isn’t set up on this device'));
    await tester.pumpAndSettle();
    expect(find.textContaining('NK Flow Basic allows 1 scanning device'), findsOneWidget);
    await tester.tap(find.text('Manage devices'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this device for scanning'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set up'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Android phone (this device)'), findsOneWidget);
    expect(demo.captureDevices.keys, [c.read(deviceIdentityProvider).id]);
    await tester.runAsync(() => c.read(licenseProvider.notifier).refresh());
    expect(c.read(canScanProvider), isTrue);
  });

  for (final (name, size) in [('desktop', const Size(1440, 900)), ('phone', const Size(390, 844))]) {
    testWidgets('every insights tab renders on $name', (tester) async {
      final c = await pumpApp(tester, size);
      await signIn(tester, c, 'owner@shop.com');
      await visit(tester, c, '/insights');
      expect(find.text('Weekly'), findsOneWidget, reason: 'reports come first');
      await tester.ensureVisible(find.widgetWithText(Tab, 'Staff'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, 'Staff'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(find.text('Staff performance'), findsOneWidget);
      expect(find.text('Revenue by employee'), findsOneWidget);
      for (final (tab, heading) in [
        ('Credit', 'Owed by customers'),
        ('Hours', 'This week'),
        ('Customers', 'Customers'),
        ('Products', 'Products'),
        ('Expiring', 'Expiring stock'),
        ('Receipts', 'Receipts'),
      ]) {
        await tester.ensureVisible(find.widgetWithText(Tab, tab));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(Tab, tab));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pumpAndSettle();
        expect(find.text(heading), findsWidgets, reason: tab);
      }
    });
  }

  testWidgets('Pro insights drill down: staff trend, customer receipts, product deliveries', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 1000));
    await signIn(tester, c, 'owner@shop.com');
    await visit(tester, c, '/insights');
    await tester.tap(find.widgetWithText(Tab, 'Staff'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grace (Cashier)').first);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Sales per day'), findsOneWidget);
    expect(find.text('What they sell most'), findsOneWidget);
    Navigator.of(tester.element(find.text('Sales per day'))).pop(); // close the sheet
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(Tab, 'Customers'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Wanjiku'), findsWidgets);

    await tester.tap(find.widgetWithText(Tab, 'Expiring'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.textContaining('batch'), findsOneWidget, reason: 'demo milk and bread carry expiry dates');
  });

  Future<void> openTab(WidgetTester tester, String tab) async {
    await tester.ensureVisible(find.widgetWithText(Tab, tab));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, tab));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
  }

  testWidgets('a manager records what a customer pays off on credit', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 1000));
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/insights');
    await openTab(tester, 'Credit');
    expect(find.text('Kamau'), findsOneWidget);
    expect(find.text('Unpaid'), findsWidgets);
    expect(find.text('Partly paid'), findsWidgets, reason: 'Achieng has paid some back');

    await tester.tap(find.text('Kamau'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Balance due'), findsOneWidget);
    await tester.tap(find.text('Record payment'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Amount paid'), '10');
    await tester.tap(find.text('Mobile'));
    await tester.tap(find.text('Save payment'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Partly paid'), findsWidgets);
    expect(find.textContaining('Paid ', findRichText: true), findsWidgets);
  });

  testWidgets('worker hours: clock in, and the manager sees who is on shift', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 1000));
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/insights');
    await openTab(tester, 'Hours');
    expect(find.text('No hours yet'), findsOneWidget);
    await tester.tap(find.text('Clock in').first);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.textContaining('On shift'), findsWidgets);
    expect(demo.shifts.single['ended_at'], isNull);
  });

  testWidgets('weekly and monthly reports', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 1000));
    await signIn(tester, c, 'owner@shop.com');
    await visit(tester, c, '/insights');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Day by day'), findsOneWidget);
    expect(find.text('Download PDF'), findsOneWidget);
    await tester.tap(find.byTooltip('Earlier'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mon '), findsWidgets, reason: 'a full week, day by day');
    await tester.tap(find.text('Monthly'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Best sellers'), findsOneWidget);
  });

  testWidgets('Basic: company information is a Pro feature', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 1000), plan: 'basic');
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/dashboard');
    await tester.tap(find.byTooltip('Shop settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Company information'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Pay more to unlock'), findsOneWidget);
  });

  testWidgets('Basic: Pro insights are locked with "pay more to unlock"', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), plan: 'basic');
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/insights');
    expect(find.text('Pay more to unlock'), findsOneWidget);
    await tester.tap(find.text('Pay more to unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Weekly & monthly reports is part of NK Flow Pro.'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // Receipts: today works, older periods are locked.
    await tester.tap(find.widgetWithText(Tab, 'Receipts'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '30 days'));
    await tester.pumpAndSettle();
    expect(find.text('Receipt archive is part of NK Flow Pro.'), findsOneWidget);
  });

  testWidgets('stock entry waits for a manager to turn on stock capture', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), plan: 'pro');
    demo.captureDevices[c.read(deviceIdentityProvider).id] = 'Test PC';
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/dashboard');
    expect(find.text('Stock capture'), findsOneWidget);
    expect(find.textContaining('Off: turn on'), findsOneWidget);

    // Counting from the product page asks to turn capture on first.
    await visit(tester, c, '/products/demo-p1');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Count'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Stock capture is off'), findsOneWidget);
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('For 2 hours'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(demo.captureOn, isTrue);
    expect(find.widgetWithText(TextField, 'Counted on the shelf'), findsOneWidget, reason: 'the count dialog opens');
  });

  testWidgets('receiving with an expiry date (Pro)', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/stock/receive');
    await tester.enterText(find.byType(TextField).first, '6161100110012');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Expiry date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('expires'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Receive stock'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    final moves = await tester.runAsync(() => c.read(inventoryApiProvider).movements(limit: 1));
    expect(moves!.single.expiryDate, isNotNull);
  });

  for (final (name, size) in [('desktop', const Size(1440, 900)), ('phone', const Size(390, 844))]) {
    testWidgets('a manager sets the receipt details on $name', (tester) async {
      final c = await pumpApp(tester, size);
      await signIn(tester, c, 'manager@shop.com');
      await visit(tester, c, '/dashboard');
      await tester.tap(find.byTooltip(name == 'phone' ? 'Account' : 'Shop settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Company information'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Company name'), findsOneWidget);
      expect(find.text('Mama Njeri Supermarket'), findsWidgets, reason: 'loaded from the server');

      await tester.enterText(find.widgetWithText(TextField, 'Company name'), 'Duka Bora');
      await tester.enterText(find.widgetWithText(TextField, 'Tax / VAT number'), 'P000111222Z');
      await tester.pumpAndSettle();
      if (name == 'phone') {
        await tester.scrollUntilVisible(
          find.text('Tax no: P000111222Z'),
          200,
          scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
        );
      }
      expect(find.text('Tax no: P000111222Z'), findsOneWidget, reason: 'the preview follows the form');

      await tester.scrollUntilVisible(
        find.text('Save'),
        name == 'phone' ? -200 : 200,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
      );
      await tester.ensureVisible(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Company information saved'), findsOneWidget);
      final saved = await tester.runAsync(() => c.read(settingsApiProvider).receipt());
      expect(saved!.shopName, 'Duka Bora');
      expect(saved.taxPin, 'P000111222Z');
    });
  }

  testWidgets('a manager shows QR codes for connecting phones', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 1000));
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/dashboard');
    await tester.tap(find.byTooltip('Shop settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect a phone'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('http://192.168.1.20:8080/pos/'), findsOneWidget);
    expect(find.text('http://192.168.1.20:8080/inventory/'), findsOneWidget);
    await tester.tap(find.text('10.0.0.5:8080'));
    await tester.pumpAndSettle();
    expect(find.text('http://10.0.0.5:8080/pos/'), findsOneWidget);
  });

  testWidgets('with a remote address, the owner\'s phone connects from anywhere', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 1400));
    demo.remoteUrl = 'https://duka-bora.nkflow.tech';
    await signIn(tester, c, 'owner@shop.com');
    await visit(tester, c, '/dashboard');
    await tester.tap(find.byTooltip('Shop settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect a phone'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('FROM ANYWHERE'), findsOneWidget);
    expect(find.text('https://duka-bora.nkflow.tech/inventory/'), findsOneWidget);
    expect(find.text('https://duka-bora.nkflow.tech/pos/'), findsOneWidget);
    // The shop's Wi-Fi codes are still there, for the tills.
    expect(find.text('http://192.168.1.20:8080/pos/'), findsOneWidget);
  });

  testWidgets('cashier-level staff do not see receipt details', (tester) async {
    final c = await pumpApp(tester, const Size(390, 844));
    await signIn(tester, c, 'clerk@shop.com');
    await visit(tester, c, '/products');
    await tester.tap(find.byTooltip('Account'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out'), findsOneWidget);
    expect(find.text('Company information'), findsNothing);
  });

  testWidgets('clerks are not sent stock alerts', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'clerk@shop.com');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(notifications.shown, isEmpty);
  });

  Future<void> checkAgain(WidgetTester tester) async {
    await tester.tap(find.text('Check again'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
  }

  testWidgets('employees only get Inventory when allowed, and only while stock capture is on', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), plan: 'pro');
    demo.captureDevices[c.read(deviceIdentityProvider).id] = 'Test PC';
    await signIn(tester, c, 'cashier@shop.com');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Your account is for the till'), findsOneWidget);
    expect(find.text('Scan'), findsNothing);

    // The manager turns on Inventory: stock capture is still off.
    demo.inventoryAccess['demo-cashier'] = true;
    await checkAgain(tester);
    expect(find.text('Stock taking is off'), findsOneWidget);

    // Capture on: scan and stock only, without costs or product pages.
    demo.captureOn = true;
    await checkAgain(tester);
    expect(find.text('Scan'), findsOneWidget);
    expect(find.text('Stock'), findsWidgets);
    expect(find.text('Products'), findsNothing);
    expect(find.text('Dashboard'), findsNothing);
    await visit(tester, c, '/products');
    expect(c.read(routerProvider).state.matchedLocation, '/scan');

    await tester.enterText(find.byType(TextField).first, DemoBackend.sampleBarcodes.first);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Fresh Milk 500ml'), findsOneWidget);
    expect(find.text('Count stock'), findsOneWidget);
    expect(find.text('Open product'), findsNothing);
    expect(find.text('Cost'), findsNothing);

    await tester.tap(find.text('Count stock'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Counted on the shelf'), findsOneWidget, reason: 'the count dialog opens');
  });

  for (final (name, size) in [('desktop', const Size(1440, 900)), ('phone', const Size(390, 844))]) {
    testWidgets('a manager adds an employee and gives them Inventory on $name', (tester) async {
      final c = await pumpApp(tester, size);
      await signIn(tester, c, 'manager@shop.com');
      await visit(tester, c, '/dashboard');
      await tester.tap(find.byTooltip(size.width >= 900 ? 'Shop settings' : 'Account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Staff'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(find.text('Grace (Cashier)'), findsOneWidget);
      expect(find.text('Amina (Manager)'), findsOneWidget);

      await tester.tap(find.text('Add employee'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Can help with stock taking'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Get join code'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^[3-9A-Y]{4}-[3-9A-Y]{4}$')), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(find.text('JOIN CODES NOT USED YET'), findsOneWidget);
      expect(find.textContaining('Till and Inventory'), findsOneWidget);

      // The employee is last in the list: its switches are Inventory, then Scan.
      await tester.tap(find.byType(Switch).at(tester.widgetList(find.byType(Switch)).length - 2));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(demo.inventoryAccess['demo-cashier'], isTrue);

      // The same person can be allowed to scan, whichever device they use.
      await tester.tap(find.byType(Switch).last);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(demo.scanStaff['demo-cashier'], isTrue);
    });
  }

  testWidgets('a manager resets an employee’s password; not a fellow manager’s', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/dashboard');
    await tester.tap(find.byTooltip('Shop settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Staff'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();

    // The low-stock alert from signing in would queue the confirmation behind it.
    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first).clearSnackBars();
    await tester.pumpAndSettle();

    // The employee and the stock clerk can be changed; the owner and the manager can't.
    expect(find.byTooltip('More'), findsNWidgets(2));
    await tester.tap(find.byTooltip('More').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset password'));
    await tester.pumpAndSettle();
    expect(find.text('Reset Grace (Cashier)’s password'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'New password'), 'grace-new-1');
    await tester.enterText(find.widgetWithText(TextField, 'New password again'), 'grace-new-1');
    await tester.tap(find.widgetWithText(FilledButton, 'Reset password'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(demo.passwordResets, ['demo-cashier']);
    expect(find.text('Reset Grace (Cashier)’s password'), findsNothing, reason: 'the dialog closes');
    expect(find.textContaining('Grace (Cashier)’s password is changed'), findsOneWidget);
  });

  for (final (name, size) in [('desktop', const Size(1440, 900)), ('phone', const Size(390, 844))]) {
    testWidgets('anyone changes their own password on $name', (tester) async {
      final c = await pumpApp(tester, size);
      await signIn(tester, c, 'clerk@shop.com');
      await tester.tap(find.byTooltip(size.width >= 900 ? 'Account and help' : 'Account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change password'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Current password'), 'old-password');
      await tester.enterText(find.widgetWithText(TextField, 'New password'), 'new-password-1');
      await tester.enterText(find.widgetWithText(TextField, 'New password again'), 'new-password-1');
      await tester.tap(find.widgetWithText(FilledButton, 'Change password'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Password changed'), findsOneWidget);
      expect(c.read(authControllerProvider).value?.user.role, Role.stockClerk);
    });
  }

  testWidgets('the owner adds a manager; a manager cannot', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await signIn(tester, c, 'owner@shop.com');
    await visit(tester, c, '/dashboard');
    await tester.tap(find.byTooltip('Shop settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Staff'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add staff'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manager'));
    await tester.pumpAndSettle();
    expect(find.text('Can help with stock taking'), findsNothing);
    await tester.tap(find.text('Get join code'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.textContaining('new manager'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp(r'^Manager · works until')), findsOneWidget);

    // A manager only adds employees.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await c.read(authControllerProvider.notifier).logout();
    await tester.pumpAndSettle();
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/dashboard');
    await tester.tap(find.byTooltip('Shop settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Staff'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add employee'));
    await tester.pumpAndSettle();
    expect(find.text('Manager'), findsNothing);
  });

  testWidgets('a new product with opening stock and a generated barcode', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 1200));
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/products/new');
    expect(find.textContaining('When more arrive later, use Receive stock'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Brown Sugar 1kg');
    await tester.enterText(find.widgetWithText(TextFormField, 'SKU'), 'SUG-1KG');
    await tester.enterText(find.widgetWithText(TextFormField, 'Selling price'), '165');
    await tester.enterText(find.widgetWithText(TextFormField, 'Opening stock'), '12');
    await tester.ensureVisible(find.widgetWithText(OutlinedButton, 'Generate'));
    await tester.tap(find.widgetWithText(OutlinedButton, 'Generate'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Prints as EAN-13'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Create product'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    final found = await tester.runAsync(() => c.read(productsApiProvider).list(query: 'SUG-1KG'));
    final sugar = found!.single;
    expect(sugar.stockQty, 12);
    expect(sugar.barcodes.single, startsWith('20'));
    expect(barcodeKindOf(sugar.barcodes.single), BarcodeKind.ean13);
  });

  testWidgets('Basic: generating barcodes and printing labels are Pro', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 1000), plan: 'basic');
    await signIn(tester, c, 'manager@shop.com');
    await visit(tester, c, '/products/demo-p1');
    await tester.ensureVisible(find.textContaining('Print labels'));
    await tester.tap(find.textContaining('Print labels'));
    await tester.pumpAndSettle();
    expect(find.text('Barcode labels is part of NK Flow Pro.'), findsOneWidget);
  });
}

/// Each connection says "ready" straight away, then relays what the test pushes.
class _ScriptedEvents extends EventsApi {
  _ScriptedEvents() : super(Dio());

  final _open = <StreamController<ServerEvent>>[];
  var connections = 0;

  @override
  Stream<ServerEvent> connect() {
    connections++;
    final c = StreamController<ServerEvent>()..add(const ServerEvent(ServerEvent.ready, {}));
    _open.add(c);
    return c.stream;
  }

  void push(ServerEvent e) {
    for (final c in _open) {
      if (!c.isClosed) c.add(e);
    }
  }

  void drop() {
    for (final c in _open) {
      c
        ..addError(const ApiException('dropped'))
        ..close();
    }
    _open.clear();
  }
}

class _RecordingNotifier implements SystemNotifier {
  final shown = <(int, String, String)>[];

  @override
  Future<void> show(int id, String title, String body) async => shown.add((id, title, body));
}
