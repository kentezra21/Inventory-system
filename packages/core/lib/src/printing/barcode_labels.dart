import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../barcode/ean.dart';
import 'escpos.dart' show toPrintable;

/// One label: a product's name, barcode and price.
class BarcodeLabel {
  const BarcodeLabel({required this.name, required this.code, this.price});

  final String name;
  final String code;

  /// Already formatted (e.g. "120.00"); null leaves the price off.
  final String? price;
}

/// A label size: a sticker sheet (A4, several labels per page) or a roll for
/// a label printer (one label per page).
class LabelFormat {
  const LabelFormat({
    required this.name,
    required this.widthMm,
    required this.heightMm,
    this.columns = 1,
    this.rows = 1,
    this.leftMm = 0,
    this.topMm = 0,
    this.gapXMm = 0,
    this.gapYMm = 0,
  });

  final String name;
  final double widthMm;
  final double heightMm;
  final int columns;
  final int rows;

  /// Where the first label starts on the sheet, and the space between labels.
  final double leftMm;
  final double topMm;
  final double gapXMm;
  final double gapYMm;

  bool get isSheet => columns * rows > 1;
  int get perPage => columns * rows;

  /// Common A4 sticker sheets (the label count is printed on the packet).
  static const sheets = [
    LabelFormat(name: '24 per sheet (70 × 37 mm)', widthMm: 70, heightMm: 37, columns: 3, rows: 8, topMm: 0.5),
    LabelFormat(name: '21 per sheet (70 × 42.3 mm)', widthMm: 70, heightMm: 42.3, columns: 3, rows: 7, topMm: 0.4),
    LabelFormat(name: '40 per sheet (52.5 × 29.7 mm)', widthMm: 52.5, heightMm: 29.7, columns: 4, rows: 10),
    LabelFormat(
      name: '65 per sheet (38.1 × 21.2 mm)',
      widthMm: 38.1,
      heightMm: 21.2,
      columns: 5,
      rows: 13,
      leftMm: 4.75,
      topMm: 10.7,
      gapXMm: 2.5,
    ),
  ];

  /// Common rolls for thermal label printers.
  static const rolls = [
    LabelFormat(name: '40 × 30 mm', widthMm: 40, heightMm: 30),
    LabelFormat(name: '50 × 25 mm', widthMm: 50, heightMm: 25),
    LabelFormat(name: '58 × 40 mm', widthMm: 58, heightMm: 40),
    LabelFormat(name: '38 × 25 mm', widthMm: 38, heightMm: 25),
  ];

  PdfPageFormat get pageFormat =>
      isSheet ? PdfPageFormat.a4.copyWith(marginTop: 0, marginBottom: 0, marginLeft: 0, marginRight: 0)
          : PdfPageFormat(widthMm * PdfPageFormat.mm, heightMm * PdfPageFormat.mm, marginAll: 0);
}

pw.Barcode _symbology(String code) => switch (barcodeKindOf(code)) {
  BarcodeKind.ean13 => pw.Barcode.ean13(),
  BarcodeKind.upcA => pw.Barcode.upcA(),
  BarcodeKind.ean8 => pw.Barcode.ean8(),
  BarcodeKind.code128 => pw.Barcode.code128(),
};

pw.Widget _label(BarcodeLabel l, double w, double h, pw.Font regular, pw.Font bold, {required bool showName}) {
  // Scanners need a blank margin each side of the bars (the "quiet zone").
  final padX = (w * 0.08).clamp(2.5 * PdfPageFormat.mm, 5 * PdfPageFormat.mm);
  final padY = 1.5 * PdfPageFormat.mm;
  final small = (h * 0.11).clamp(5.0, 9.0);
  return pw.Container(
    width: w,
    height: h,
    padding: pw.EdgeInsets.symmetric(horizontal: padX, vertical: padY),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (showName)
          pw.Text(
            toPrintable(l.name),
            maxLines: 1,
            overflow: pw.TextOverflow.clip,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(font: regular, fontSize: small),
          ),
        pw.Expanded(
          child: pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 1),
            child: pw.BarcodeWidget(
              barcode: _symbology(l.code),
              data: l.code,
              drawText: true,
              textStyle: pw.TextStyle(font: regular, fontSize: small * 0.9),
            ),
          ),
        ),
        if (l.price != null)
          pw.Text(
            toPrintable(l.price!),
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(font: bold, fontSize: small * 1.25),
          ),
      ],
    ),
  );
}

/// The labels as a PDF in [format]. On a sheet, [skip] leaves the first
/// labels blank, for a sheet that's partly used already.
Future<Uint8List> barcodeLabelsPdf(
  List<BarcodeLabel> labels,
  LabelFormat format, {
  int skip = 0,
  bool showName = true,
}) async {
  final regular = pw.Font.helvetica();
  final bold = pw.Font.helveticaBold();
  const mm = PdfPageFormat.mm;
  final w = format.widthMm * mm;
  final h = format.heightMm * mm;
  final doc = pw.Document(title: 'Barcode labels', creator: 'NK Flow');

  if (!format.isSheet) {
    for (final l in labels) {
      doc.addPage(
        pw.Page(pageFormat: format.pageFormat, build: (_) => _label(l, w, h, regular, bold, showName: showName)),
      );
    }
    return doc.save();
  }

  final cells = <BarcodeLabel?>[...List.filled(skip.clamp(0, format.perPage - 1), null), ...labels];
  for (var start = 0; start < cells.length; start += format.perPage) {
    final page = cells.sublist(start, (start + format.perPage).clamp(0, cells.length));
    doc.addPage(
      pw.Page(
        pageFormat: format.pageFormat,
        build: (_) => pw.Padding(
          padding: pw.EdgeInsets.only(left: format.leftMm * mm, top: format.topMm * mm),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              for (var r = 0; r * format.columns < page.length; r++)
                pw.Padding(
                  padding: pw.EdgeInsets.only(bottom: format.gapYMm * mm),
                  child: pw.Row(
                    children: [
                      for (var c = 0; c < format.columns; c++)
                        pw.Padding(
                          padding: pw.EdgeInsets.only(right: format.gapXMm * mm),
                          child: switch (r * format.columns + c < page.length ? page[r * format.columns + c] : null) {
                            final l? => _label(l, w, h, regular, bold, showName: showName),
                            null => pw.SizedBox(width: w, height: h),
                          },
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
  return doc.save();
}
