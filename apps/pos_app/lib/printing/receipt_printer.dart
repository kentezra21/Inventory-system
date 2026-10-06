import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'printer_settings.dart';
import 'transports.dart';

/// Where the till keeps the last receipt header it fetched, so receipts
/// printed offline still carry the shop's name.
final receiptHeaderStorageProvider = Provider<TokenStorage>(
  (ref) => SecureTokenStorage(key: ApiConfig.demoMode ? 'demo_receipt_header' : 'receipt_header'),
);

final receiptPrinterProvider = Provider<ReceiptPrinter>(ReceiptPrinter.new);

/// Prints receipts on this till's printer.
class ReceiptPrinter {
  ReceiptPrinter(this._ref);

  final Ref _ref;
  ReceiptHeader? _header;
  DateTime? _fetchedAt;
  Future<ReceiptHeader?>? _fetching;

  static const _fresh = Duration(minutes: 10);

  PrinterTransports get _io => _ref.read(printerTransportsProvider);

  Future<PrinterSettings> settings() => _ref.read(printerSettingsProvider.future);

  /// Prints [sale] on [using] (default: this till's printer). A [copy] is
  /// marked COPY and printed once. [drawer] opens the cash drawer when the
  /// till is set to and the sale took cash. Throws [PrinterException].
  Future<void> printSale(Sale sale, {bool copy = false, bool drawer = false, PrinterSettings? using}) async {
    final s = using ?? await settings();
    if (!s.isSet) throw const PrinterException('Set up a receipt printer first, from the account menu.');
    final lines = layoutReceipt(sale, await header(), columns: s.columns, copy: copy);
    final title = sale.isPending ? 'Receipt ${offlineRef(sale)}' : 'Receipt ${sale.receiptNo}';
    final cash = sale.payments.any((p) => p.method == PaymentMethod.cash);
    await _send(s, lines, copies: copy ? 1 : s.copies, drawer: drawer && !copy && cash && s.openDrawer, title: title);
  }

  /// Opens the cash drawer on a cash sale that isn't printed.
  Future<void> openDrawer() async {
    final s = await settings();
    if (!s.isSet || !s.kind.isThermal || !s.openDrawer) return;
    await _raw(s, drawerKick(), 'Cash drawer');
  }

  /// Prints a test page on [s].
  Future<void> printTest(PrinterSettings s) async {
    final h = await header();
    final lines = testPage(columns: s.columns, shopName: h.shopName, printerName: s.displayName);
    await _send(s, lines, copies: 1, drawer: false, title: 'Printer test');
  }

  Future<void> _send(
    PrinterSettings s,
    List<ReceiptLine> lines, {
    required int copies,
    required bool drawer,
    required String title,
  }) async {
    if (s.kind.isThermal) {
      return _raw(s, receiptToEscPos(lines, copies: copies, openDrawer: drawer), title);
    }
    try {
      for (var i = 0; i < copies; i++) {
        final ok = await _io.printPage(lines, paperMm: s.paperMm, printerUrl: s.address, title: title);
        if (!ok) throw const PrinterException('Printing was cancelled.');
      }
    } on PrinterException {
      rethrow;
    } catch (e) {
      throw PrinterException('Couldn’t print: $e');
    }
  }

  Future<void> _raw(PrinterSettings s, List<int> bytes, String title) async {
    final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    try {
      switch (s.kind) {
        case PrinterKind.network:
          await _io.sendNetwork(s.address, data);
        case PrinterKind.windows:
          await _io.sendWindows(s.address, data, document: title);
        case PrinterKind.bluetooth:
          await _io.sendBluetooth(s.address, data);
        case PrinterKind.none || PrinterKind.system:
          break;
      }
    } on PrinterException {
      rethrow;
    } catch (e) {
      throw PrinterException('Couldn’t print: $e');
    }
  }

  /// The shop's receipt header: from memory, else the copy saved on the till,
  /// refreshed from the server in the background every few minutes. A
  /// receipt never waits long on a slow network.
  Future<ReceiptHeader> header() async {
    final now = DateTime.now();
    if (_header != null) {
      if (_fetchedAt == null || now.difference(_fetchedAt!) > _fresh) unawaited(_refresh());
      return _header!;
    }
    final saved = await _readSaved();
    if (saved != null) {
      _header = saved;
      unawaited(_refresh());
      return saved;
    }
    return await _refresh() ?? const ReceiptHeader();
  }

  /// Forgets the header so the next receipt fetches it again.
  void refreshHeader() => _fetchedAt = null;

  Future<ReceiptHeader?> _refresh() {
    final f = _fetching ??= _fetch();
    f.whenComplete(() {
      if (identical(_fetching, f)) _fetching = null;
    });
    return f;
  }

  /// Never throws: null when the server can't be reached.
  Future<ReceiptHeader?> _fetch() async {
    try {
      final h = await _ref.read(settingsApiProvider).receipt().timeout(const Duration(seconds: 4));
      _header = h;
      _fetchedAt = DateTime.now();
      try {
        await _ref.read(receiptHeaderStorageProvider).write(jsonEncode(h.toJson()));
      } catch (_) {}
      return h;
    } catch (_) {
      return null;
    }
  }

  Future<ReceiptHeader?> _readSaved() async {
    try {
      final raw = await _ref.read(receiptHeaderStorageProvider).read();
      if (raw == null || raw.isEmpty) return null;
      return ReceiptHeader.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}
