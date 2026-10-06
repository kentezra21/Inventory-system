import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'transports_web.dart' if (dart.library.io) 'transports_io.dart' as platform;

/// A printing problem to show the cashier, in words they can act on.
class PrinterException implements Exception {
  const PrinterException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A printer the till can choose.
typedef PrinterChoice = ({String name, String address, bool isDefault});

/// The ways bytes and pages reach printers. Tests replace it with a fake.
class PrinterTransports {
  const PrinterTransports();

  static const _bluetooth = MethodChannel('dukaflow/bluetooth_printer');

  /// Sends ESC/POS to a printer on the network, by default on port 9100.
  Future<void> sendNetwork(String address, Uint8List bytes) {
    final (host, port) = parseNetworkAddress(address);
    return platform.sendNetwork(host, port, bytes);
  }

  /// Sends ESC/POS through the Windows print queue, unchanged.
  Future<void> sendWindows(String printerName, Uint8List bytes, {String document = 'Receipt'}) =>
      platform.sendWindowsRaw(printerName, bytes, document);

  /// Sends ESC/POS to a paired Bluetooth printer (Android).
  Future<void> sendBluetooth(String address, Uint8List bytes) async {
    try {
      await _bluetooth.invokeMethod<void>('print', {'address': address, 'bytes': bytes});
    } on PlatformException catch (e) {
      throw PrinterException(e.message ?? 'The Bluetooth printer didn’t answer.');
    } on MissingPluginException {
      throw const PrinterException('Bluetooth printing works on Android tills.');
    }
  }

  /// Bluetooth devices paired in Android settings.
  Future<List<PrinterChoice>> bluetoothPrinters() async {
    try {
      final list = await _bluetooth.invokeListMethod<Map<Object?, Object?>>('paired') ?? const [];
      return [for (final d in list) (name: '${d['name']}', address: '${d['address']}', isDefault: false)];
    } on PlatformException catch (e) {
      throw PrinterException(e.message ?? 'Couldn’t list Bluetooth printers.');
    } on MissingPluginException {
      return const [];
    }
  }

  /// Printers installed on this computer.
  Future<List<PrinterChoice>> installedPrinters() async {
    try {
      return [for (final p in await listSystemPrinters()) (name: p.name, address: p.url, isDefault: p.isDefault)];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Prints a receipt as a page: straight to [printerUrl], or through the
  /// print dialog when it's empty. Returns false if the dialog was cancelled.
  Future<bool> printPage(
    List<ReceiptLine> lines, {
    required int paperMm,
    String printerUrl = '',
    String title = 'Receipt',
  }) {
    if (printerUrl.isEmpty) return printReceiptWithDialog(lines, paperMm: paperMm, title: title);
    return printReceiptDirect(lines, printerUrl: printerUrl, paperMm: paperMm, title: title);
  }
}

final printerTransportsProvider = Provider<PrinterTransports>((ref) => const PrinterTransports());

/// "192.168.1.50" → (192.168.1.50, 9100); "printer.local:9101" → port 9101.
(String, int) parseNetworkAddress(String address) {
  final a = address.trim();
  final colon = a.lastIndexOf(':');
  if (colon > 0 && !a.contains(']')) {
    final port = int.tryParse(a.substring(colon + 1));
    if (port != null && port > 0 && port < 65536) return (a.substring(0, colon), port);
  }
  return (a, 9100);
}
