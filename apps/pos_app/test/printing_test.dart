import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/printing/printer_settings.dart';
import 'package:pos_app/printing/transports.dart';

void main() {
  test('network printing delivers the bytes to port 9100-style printers', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final received = Completer<List<int>>();
    server.listen((client) async {
      final bytes = <int>[];
      await client.forEach(bytes.addAll);
      received.complete(bytes);
    });
    final bytes = receiptToEscPos(const [ReceiptLine('Hello till')]);
    await const PrinterTransports().sendNetwork('127.0.0.1:${server.port}', bytes);
    expect(await received.future.timeout(const Duration(seconds: 5)), bytes);
  });

  test('an unreachable network printer gives a clear message', () async {
    // Bind and close a port so nothing is listening on it.
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    await expectLater(
      const PrinterTransports().sendNetwork('127.0.0.1:$port', Uint8List.fromList([1])),
      throwsA(isA<PrinterException>().having((e) => e.message, 'message', contains('Couldn’t reach the printer'))),
    );
  });

  test('network addresses default to port 9100', () {
    expect(parseNetworkAddress('192.168.1.50'), ('192.168.1.50', 9100));
    expect(parseNetworkAddress(' 192.168.1.50:9101 '), ('192.168.1.50', 9101));
    expect(parseNetworkAddress('printer.local:abc'), ('printer.local:abc', 9100));
  });

  test('printer settings round-trip and know when they are complete', () {
    const s = PrinterSettings(kind: PrinterKind.bluetooth, address: 'AA:BB', name: 'XP-58', paperMm: 58, copies: 2);
    final back = PrinterSettings.fromJson(s.toJson());
    expect(back, s);
    expect(back.columns, 32);
    expect(back.isSet, isTrue);
    expect(const PrinterSettings(kind: PrinterKind.network).isSet, isFalse);
    expect(const PrinterSettings(kind: PrinterKind.system).isSet, isTrue, reason: 'the print dialog needs no address');
    expect(PrinterSettings.fromJson(const {'kind': 'laser', 'copies': 9}).kind, PrinterKind.none);
    expect(PrinterSettings.fromJson(const {'copies': 9}).copies, 3);
  });

  test('each platform offers the printers it can reach', () {
    expect(availablePrinterKinds(web: true), [PrinterKind.none, PrinterKind.system]);
    expect(availablePrinterKinds(web: false, platform: TargetPlatform.android), contains(PrinterKind.bluetooth));
    expect(availablePrinterKinds(web: false, platform: TargetPlatform.windows), contains(PrinterKind.windows));
    expect(availablePrinterKinds(web: false, platform: TargetPlatform.iOS), isNot(contains(PrinterKind.bluetooth)));
  });
}
