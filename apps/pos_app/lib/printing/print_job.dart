import 'dart:async';

import 'package:core/core.dart';

import 'receipt_printer.dart';
import 'transports.dart';

/// Printing one sale's receipt from a receipt dialog. The first receipt that
/// prints is the original; every print after it is marked COPY and logged on
/// the server for the receipt audit trail.
class ReceiptPrintJob {
  ReceiptPrintJob(this._printer, this._sales, this.sale, {this._printed = false});

  final ReceiptPrinter _printer;
  final SalesApi _sales;
  final Sale sale;
  bool _printed;

  /// True once a receipt for this sale has come out of the printer.
  bool get printed => _printed;

  /// Prints the receipt. [drawer] opens the cash drawer on a cash sale's
  /// original. Completes with null once printed, or with what went wrong.
  Future<String?> print({bool drawer = false}) async {
    final copy = _printed;
    try {
      await _printer.printSale(sale, copy: copy, drawer: drawer && !copy);
    } on PrinterException catch (e) {
      return e.message;
    }
    _printed = true;
    if (copy && !sale.isPending) {
      // The audit log is best effort: a reprint never fails because of it.
      unawaited(_sales.recordCopy(sale.id, reason: 'Reprinted at the till').then((_) {}, onError: (_) {}));
    }
    return null;
  }
}
