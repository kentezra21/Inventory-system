import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'transports.dart';

/// Sends [bytes] to a printer's raw port (JetDirect, usually 9100).
Future<void> sendNetwork(String host, int port, Uint8List bytes) async {
  if (host.isEmpty) throw const PrinterException('Enter the printer’s IP address.');
  Socket socket;
  try {
    socket = await Socket.connect(host, port, timeout: const Duration(seconds: 5));
  } on SocketException {
    throw PrinterException(
      'Couldn’t reach the printer at $host. Check it is on and connected to the same network as this till.',
    );
  }
  try {
    socket.add(bytes);
    await socket.flush().timeout(const Duration(seconds: 10));
    await socket.close().timeout(const Duration(seconds: 5));
  } on Exception {
    throw PrinterException('The printer at $host stopped answering. Check it has paper and try again.');
  } finally {
    socket.destroy();
  }
}

/// Puts [bytes] in the Windows print queue as RAW data, so they reach the
/// printer untouched by the driver.
Future<void> sendWindowsRaw(String printer, Uint8List bytes, String document) async {
  if (!Platform.isWindows) throw const PrinterException('Windows printers work from the Windows till.');
  if (printer.isEmpty) throw const PrinterException('Choose a printer first.');
  final error = await Isolate.run(() => _rawPrint(printer, bytes, document));
  if (error != null) throw PrinterException(error);
}

final class _DocInfo1 extends Struct {
  external Pointer<Utf16> pDocName;
  external Pointer<Utf16> pOutputFile;
  external Pointer<Utf16> pDatatype;
}

typedef _OpenPrinterC = Int32 Function(Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>);
typedef _OpenPrinterDart = int Function(Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>);
typedef _StartDocC = Uint32 Function(IntPtr, Uint32, Pointer<_DocInfo1>);
typedef _StartDocDart = int Function(int, int, Pointer<_DocInfo1>);
typedef _HandleC = Int32 Function(IntPtr);
typedef _HandleDart = int Function(int);
typedef _WriteC = Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>);
typedef _WriteDart = int Function(int, Pointer<Uint8>, int, Pointer<Uint32>);

/// Runs on a background isolate. Returns an error message, or null.
String? _rawPrint(String printer, Uint8List bytes, String document) {
  final spool = DynamicLibrary.open('winspool.drv');
  final open = spool.lookupFunction<_OpenPrinterC, _OpenPrinterDart>('OpenPrinterW');
  final startDoc = spool.lookupFunction<_StartDocC, _StartDocDart>('StartDocPrinterW');
  final startPage = spool.lookupFunction<_HandleC, _HandleDart>('StartPagePrinter');
  final write = spool.lookupFunction<_WriteC, _WriteDart>('WritePrinter');
  final endPage = spool.lookupFunction<_HandleC, _HandleDart>('EndPagePrinter');
  final endDoc = spool.lookupFunction<_HandleC, _HandleDart>('EndDocPrinter');
  final close = spool.lookupFunction<_HandleC, _HandleDart>('ClosePrinter');

  return using((arena) {
    final handle = arena<IntPtr>();
    if (open(printer.toNativeUtf16(allocator: arena), handle, nullptr) == 0) {
      return 'Windows can’t find the printer “$printer”. Check it is installed and turned on.';
    }
    final h = handle.value;
    try {
      final doc = arena<_DocInfo1>();
      doc.ref
        ..pDocName = document.toNativeUtf16(allocator: arena)
        ..pOutputFile = nullptr
        ..pDatatype = 'RAW'.toNativeUtf16(allocator: arena);
      if (startDoc(h, 1, doc) == 0) {
        return 'The printer “$printer” refused the receipt. Its driver may not accept raw printing; '
            'choose “Print dialog” instead.';
      }
      try {
        startPage(h);
        final buffer = arena<Uint8>(bytes.length);
        buffer.asTypedList(bytes.length).setAll(0, bytes);
        final written = arena<Uint32>();
        final ok = write(h, buffer, bytes.length, written) != 0 && written.value == bytes.length;
        endPage(h);
        return ok ? null : 'Couldn’t send the receipt to “$printer”.';
      } finally {
        endDoc(h);
      }
    } finally {
      close(h);
    }
  });
}
