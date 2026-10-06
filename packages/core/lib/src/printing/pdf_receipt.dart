import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'escpos.dart' show toPrintable;
import 'receipt_layout.dart';

/// A laid-out receipt as a PDF on a paper roll of [paperMm] (58 or 80), in a
/// fixed-width font so it looks the same as on a thermal printer. Used for
/// printers with a normal driver and for the system print dialog.
Future<Uint8List> receiptPdf(List<ReceiptLine> lines, {int paperMm = 80, String title = 'Receipt'}) async {
  final columns = columnsFor(paperMm);
  const margin = 3 * PdfPageFormat.mm;
  final width = paperMm * PdfPageFormat.mm;
  // Courier glyphs are 0.6 em wide: size the font so a line fills the paper.
  final size = (width - 2 * margin) / (columns * 0.6);
  final regular = pw.Font.courier();
  final bold = pw.Font.courierBold();
  final doc = pw.Document(title: title, creator: 'Dukaflow');
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat(width, double.infinity, marginAll: margin),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          for (final l in lines)
            pw.Text(
              // Keep blank lines their height; PDF fonts here are Latin-1 only.
              l.text.isEmpty ? ' ' : toPrintable(l.text),
              textAlign: switch (l.align) {
                ReceiptAlign.left => pw.TextAlign.left,
                ReceiptAlign.center => pw.TextAlign.center,
                ReceiptAlign.right => pw.TextAlign.right,
              },
              style: pw.TextStyle(font: l.bold ? bold : regular, fontSize: l.large ? size * 2 : size, lineSpacing: 1),
            ),
        ],
      ),
    ),
  );
  return doc.save();
}

/// Opens the system print dialog for a receipt (works on every platform,
/// including the web). Returns false if the person cancelled.
Future<bool> printReceiptWithDialog(List<ReceiptLine> lines, {int paperMm = 80, String title = 'Receipt'}) async {
  final bytes = await receiptPdf(lines, paperMm: paperMm, title: title);
  return Printing.layoutPdf(name: title, onLayout: (_) async => bytes, dynamicLayout: false);
}

/// A printer installed on this computer (Windows, macOS, Linux).
typedef SystemPrinter = ({String name, String url, bool isDefault});

/// The printers installed on this computer, default first. Empty where the
/// platform can't list them (phones, the web).
Future<List<SystemPrinter>> listSystemPrinters() async {
  final info = await Printing.info();
  if (!info.canListPrinters) return const [];
  final printers = await Printing.listPrinters();
  return [for (final p in printers.where((p) => p.isAvailable)) (name: p.name, url: p.url, isDefault: p.isDefault)]
    ..sort((a, b) => a.isDefault == b.isDefault ? a.name.compareTo(b.name) : (a.isDefault ? -1 : 1));
}

/// Prints a receipt straight to an installed printer, without a dialog,
/// through its normal driver. Returns false if the printer refused it.
Future<bool> printReceiptDirect(
  List<ReceiptLine> lines, {
  required String printerUrl,
  int paperMm = 80,
  String title = 'Receipt',
}) async {
  final bytes = await receiptPdf(lines, paperMm: paperMm, title: title);
  return Printing.directPrintPdf(
    printer: Printer(url: printerUrl),
    name: title,
    onLayout: (_) async => bytes,
    dynamicLayout: false,
  );
}
