import 'dart:async';
import 'dart:convert';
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
import 'package:pos_app/printing/printer_settings.dart';
import 'package:pos_app/printing/receipt_printer.dart';
import 'package:pos_app/printing/transports.dart';

/// Drives the till against the in-memory demo backend at desktop and phone
/// sizes, in light and dark mode, so layout overflows fail the test.
void main() {
  late _Network network;
  late LocalDb db;

  late DemoBackend backend;
  late _FakeTransports printers;
  late InMemoryTokenStorage printerStorage;

  Future<ProviderContainer> pumpApp(
    WidgetTester tester,
    Size size, {
    String? plan,
    String billing = 'active',
    PrinterSettings? printer,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    backend = DemoBackend(latency: Duration.zero, plan: plan, billing: billing);
    network = _Network(backend);
    final demo = network;
    // Synchronous stream closing keeps drift from leaving timers behind.
    db = LocalDb(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    printers = _FakeTransports();
    printerStorage = InMemoryTokenStorage();
    if (printer != null) await printerStorage.write(jsonEncode(printer.toJson()));
    final container = ProviderContainer(
      overrides: [
        localDbProvider.overrideWithValue(db),
        connectivityProvider.overrideWith((ref) => network.connected.stream),
        tokenStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        printerStorageProvider.overrideWithValue(printerStorage),
        receiptHeaderStorageProvider.overrideWithValue(InMemoryTokenStorage()),
        printerTransportsProvider.overrideWithValue(printers),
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

  testWidgets('a till on a shop not activated yet asks for the owner', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), plan: 'pro', billing: 'not_activated');
    expect(find.text('Activate Dukaflow'), findsOneWidget);
    expect(find.textContaining('Ask the owner'), findsOneWidget);
    expect(find.text('No items yet'), findsNothing, reason: 'nothing to sell until the shop is activated');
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

  Future<void> sellMilk(WidgetTester tester) async {
    await scan(tester, DemoBackend.sampleBarcodes.first);
    await tester.tap(find.textContaining('Charge'));
    await settle(tester);
    await tester.tap(find.text('Exact'));
    await settle(tester);
    await tester.tap(find.textContaining('Complete'));
    await settle(tester);
    await settle(tester);
  }

  /// Scrolls the page until [f] is built and on screen.
  Future<void> reveal(WidgetTester tester, Finder f, {bool up = false}) async {
    await tester.scrollUntilVisible(f, up ? -200 : 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
  }

  const lanPrinter = PrinterSettings(kind: PrinterKind.network, address: '192.168.1.50', paperMm: 58, openDrawer: true);

  testWidgets('a sale prints its receipt; printing again makes a copy', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), printer: lanPrinter);
    await sellMilk(tester);
    expect(find.text('Sale complete'), findsOneWidget);
    expect(find.text('Printed'), findsOneWidget);
    expect(printers.sent, hasLength(1));
    final first = printers.sent.single;
    expect(first.address, '192.168.1.50');
    expect(first.text, contains('SALES RECEIPT #'));
    expect(first.text, contains('Mama Njeri'), reason: 'the shop header from the server');
    expect(first.text, isNot(contains('COPY')));
    expect(_has(first.bytes, [0x1b, 0x70, 0x00]), isTrue, reason: 'cash sale opens the drawer');

    await tester.tap(find.text('Print again'));
    await settle(tester);
    expect(printers.sent, hasLength(2));
    expect(printers.sent.last.text, contains('COPY'));
    expect(_has(printers.sent.last.bytes, [0x1b, 0x70, 0x00]), isFalse, reason: 'a copy never opens the drawer');

    await tester.tap(find.text('New sale'));
    await settle(tester);
    expect(find.text('No items yet'), findsOneWidget);
    await done(tester, c);
  });

  testWidgets('a printer problem never stops the sale', (tester) async {
    final c = await pumpApp(tester, const Size(390, 844), printer: lanPrinter);
    printers.fail = 'Couldn’t reach the printer at 192.168.1.50.';
    await sellMilk(tester);
    expect(find.text('Sale complete'), findsOneWidget);
    expect(find.text('Couldn’t reach the printer at 192.168.1.50.'), findsOneWidget);
    expect(c.read(outboxProvider).value, isEmpty, reason: 'the sale was recorded');

    printers.fail = null;
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('Printed'), findsOneWidget);
    expect(printers.sent.single.text, isNot(contains('COPY')), reason: 'the first receipt to print is the original');
    await done(tester, c);
  });

  testWidgets('without a printer the receipt has no print button', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900));
    await sellMilk(tester);
    expect(find.text('Sale complete'), findsOneWidget);
    expect(find.text('Print'), findsNothing);
    expect(printers.sent, isEmpty);
    await done(tester, c);
  });

  for (final (name, size) in [('desktop', const Size(1440, 900)), ('phone', const Size(390, 844))]) {
    testWidgets('setting up a printer on $name', (tester) async {
      final c = await pumpApp(tester, size);
      await tester.tap(find.byTooltip('Account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Receipt printer'));
      await settle(tester);
      expect(find.text('No printer'), findsOneWidget);

      // A paired Bluetooth printer.
      await tester.tap(find.text('Bluetooth printer'));
      await settle(tester);
      await reveal(tester, find.text('XP-58 Printer'));
      await tester.tap(find.text('XP-58 Printer'));
      await settle(tester);
      await reveal(tester, find.text('58 mm'));
      await tester.tap(find.text('58 mm'));
      await settle(tester);
      await reveal(tester, find.text('Print test page'));
      await tester.tap(find.text('Print test page'));
      await settle(tester);
      expect(printers.sent.single.kind, 'bluetooth');
      expect(printers.sent.single.address, '66:22:B3:01:02:03');
      expect(printers.sent.single.text, contains('Printer test'));
      expect(find.textContaining('Test page sent'), findsOneWidget);

      // Switch to a network printer and save.
      await reveal(tester, find.text('Network printer'), up: true);
      await tester.tap(find.text('Network printer'));
      await settle(tester);
      await tester.enterText(find.widgetWithText(TextField, 'IP address'), '192.168.1.77');
      await settle(tester);
      await reveal(tester, find.text('Save'));
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(find.text('Printer saved: 192.168.1.77'), findsOneWidget);
      final saved = PrinterSettings.fromJson(jsonDecode((await printerStorage.read())!) as Map<String, dynamic>);
      expect(saved.kind, PrinterKind.network);
      expect(saved.address, '192.168.1.77');
      expect(saved.paperMm, 58);
      expect(c.read(printerSettingsProvider).value, saved);
      await done(tester, c);
    });
  }

  testWidgets('reprinting from the end of day prints a copy', (tester) async {
    final c = await pumpApp(tester, const Size(1440, 900), printer: lanPrinter.copyWith(autoPrint: false));
    await sellMilk(tester);
    // Printing after each sale is off, but the cash drawer still opens.
    expect(printers.sent.single.bytes, drawerKick());
    printers.sent.clear();
    await tester.tap(find.text('New sale'));
    await settle(tester);
    await tester.tap(find.byIcon(Icons.receipt_long_outlined));
    await settle(tester);
    await tester.tap(find.textContaining('#').first);
    await settle(tester);
    await tester.tap(find.text('Print'));
    await settle(tester);
    expect(printers.sent.single.text, contains('COPY'));
    expect(_has(printers.sent.single.bytes, [0x1b, 0x70, 0x00]), isFalse, reason: 'a copy never opens the drawer');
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

bool _has(List<int> bytes, List<int> seq) {
  for (var i = 0; i + seq.length <= bytes.length; i++) {
    var ok = true;
    for (var j = 0; j < seq.length && ok; j++) {
      ok = bytes[i + j] == seq[j];
    }
    if (ok) return true;
  }
  return false;
}

typedef _Sent = ({String kind, String address, Uint8List bytes, String text});

/// Records what the till sends to printers instead of sending it.
class _FakeTransports extends PrinterTransports {
  final sent = <_Sent>[];

  /// When set, every print fails with this message.
  String? fail;

  void _send(String kind, String address, Uint8List bytes) {
    if (fail != null) throw PrinterException(fail!);
    sent.add((kind: kind, address: address, bytes: bytes, text: String.fromCharCodes(bytes)));
  }

  @override
  Future<void> sendNetwork(String address, Uint8List bytes) async => _send('network', address, bytes);

  @override
  Future<void> sendWindows(String printerName, Uint8List bytes, {String document = 'Receipt'}) async =>
      _send('windows', printerName, bytes);

  @override
  Future<void> sendBluetooth(String address, Uint8List bytes) async => _send('bluetooth', address, bytes);

  @override
  Future<List<PrinterChoice>> bluetoothPrinters() async => const [
    (name: 'XP-58 Printer', address: '66:22:B3:01:02:03', isDefault: false),
  ];

  @override
  Future<List<PrinterChoice>> installedPrinters() async => const [(name: 'POS-80', address: 'POS-80', isDefault: true)];
}
