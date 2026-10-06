import 'dart:typed_data';

import 'transports.dart';

// Browsers can't open sockets or reach the print queue directly; the web
// till prints through the print dialog.

Future<void> sendNetwork(String host, int port, Uint8List bytes) =>
    Future.error(const PrinterException('Network printers work from the Windows and Android tills.'));

Future<void> sendWindowsRaw(String printer, Uint8List bytes, String document) =>
    Future.error(const PrinterException('Windows printers work from the Windows till.'));
