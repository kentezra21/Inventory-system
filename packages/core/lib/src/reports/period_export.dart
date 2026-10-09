import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../api/pro_ops_api.dart';
import '../money.dart';
import '../printing/escpos.dart' show toPrintable;
import '../printing/receipt_layout.dart';
import '../quantity.dart';
import '../ui/clock_button.dart' show formatHours;
import '../ui/receipt_view.dart' show formatDate;
import 'save_file_io.dart' if (dart.library.js_interop) 'save_file_web.dart' as impl;

/// Saves a file: a download in the browser, Downloads on a PC, the share
/// sheet on a phone. Returns where it went, for "Saved to ...".
Future<String> saveFile(String name, Uint8List bytes, String mimeType) => impl.saveFile(name, bytes, mimeType);

/// "Week of 6 Oct 2026" or "October 2026" style title plus the dates.
String periodTitle(PeriodReport r, {required bool monthly}) {
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  if (monthly) return 'Monthly report: ${months[r.range.from.month - 1]} ${r.range.from.year}';
  final last = r.range.to.subtract(const Duration(days: 1));
  return 'Weekly report: ${formatDate(r.range.from)} to ${formatDate(last)}';
}

/// A file name like nkflow-report-2026-10-06.pdf.
String periodFileName(PeriodReport r, String extension) {
  String two(int n) => n.toString().padLeft(2, '0');
  final d = r.range.from;
  return 'nkflow-report-${d.year}-${two(d.month)}-${two(d.day)}.$extension';
}

String _money(int cents) => formatCents(cents);

/// The report as a spreadsheet (CSV, opens in Excel): sections one after the
/// other, each with its own header row.
String periodReportCsv(PeriodReport r, {required bool monthly, HoursReport? hours, ReceiptHeader? company}) {
  final rows = <List<Object?>>[];
  void blank() => rows.add(const []);
  if (company != null && company.shopName.isNotEmpty) rows.add([company.shopName]);
  rows.add([periodTitle(r, monthly: monthly)]);
  blank();
  final s = r.summary;
  rows
    ..add(['Summary', 'Amount'])
    ..add(['Sales', s.saleCount])
    ..add(['Sales total', _money(s.totalCents)])
    ..add(['Discounts', _money(s.discountCents)])
    ..add(['VAT included', _money(s.taxCents)]);
  if (s.costCents != null) {
    rows
      ..add(['Cost of goods', _money(s.costCents!)])
      ..add(['Gross profit', _money(s.totalCents - s.costCents!)]);
  }
  blank();
  rows.add(['Payment method', 'Amount', 'Sales']);
  for (final m in s.byMethod) {
    rows.add([paymentLabel(m.method), _money(m.amountCents), m.count]);
  }
  blank();
  rows
    ..add(['Credit', 'Amount'])
    ..add(['Given on credit', _money(r.credit.givenCents)])
    ..add(['Collected', _money(r.credit.collectedCents)])
    ..add(['Owed now', _money(r.credit.outstandingCents)]);
  blank();
  rows.add(['Day', 'Sales', 'Total']);
  for (final d in r.days) {
    rows.add([d.date, d.saleCount, _money(d.totalCents)]);
  }
  blank();
  rows.add(['Product', 'Quantity', 'Revenue']);
  for (final t in r.topProducts) {
    rows.add([t.name, formatQty(t.qty), _money(t.revenueCents)]);
  }
  blank();
  rows.add(['Served by', 'Sales', 'Total']);
  for (final g in r.byCashier) {
    rows.add([g.name, g.saleCount, _money(g.totalCents)]);
  }
  if (hours != null) {
    blank();
    rows.add(['Worker', 'Hours', 'Shifts']);
    for (final p in hours.people) {
      rows.add([p.name, (p.seconds / 3600).toStringAsFixed(2), p.shifts]);
    }
  }
  String cell(Object? v) {
    final t = '${v ?? ''}';
    return t.contains(RegExp('[",\n]')) ? '"${t.replaceAll('"', '""')}"' : t;
  }

  return '${rows.map((r) => r.map(cell).join(',')).join('\r\n')}\r\n';
}

Uint8List periodReportCsvBytes(PeriodReport r, {required bool monthly, HoursReport? hours, ReceiptHeader? company}) =>
    // A byte-order mark so Excel reads the file as UTF-8.
    Uint8List.fromList([
      0xEF,
      0xBB,
      0xBF,
      ...utf8.encode(periodReportCsv(r, monthly: monthly, hours: hours, company: company)),
    ]);

/// The report as an A4 PDF, with the company's details at the top.
Future<Uint8List> periodReportPdf(
  PeriodReport r, {
  required bool monthly,
  HoursReport? hours,
  ReceiptHeader company = const ReceiptHeader(),
}) async {
  String t(String s) => toPrintable(s); // the built-in PDF fonts are Latin-1 only
  final doc = pw.Document(
    title: periodTitle(r, monthly: monthly),
    creator: 'NK Flow',
  );
  final s = r.summary;
  pw.Widget heading(String text) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
    child: pw.Text(t(text), style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
  );
  pw.Widget table(List<String> head, List<List<String>> rows, {Set<int> right = const {}}) =>
      pw.TableHelper.fromTextArray(
        headers: [for (final h in head) t(h)],
        data: [
          for (final row in rows) [for (final c in row) t(c)],
        ],
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
        cellStyle: const pw.TextStyle(fontSize: 9),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
        cellAlignments: {for (final i in right) i: pw.Alignment.centerRight},
        border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: 0.5)),
      );
  final contact = [
    company.address.replaceAll('\n', ', '),
    if (company.phone.isNotEmpty) 'Tel ${company.phone}',
    company.email,
    if (company.taxPin.isNotEmpty) 'Tax no ${company.taxPin}',
  ].where((x) => x.trim().isNotEmpty).join(' · ');

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${c.pageNumber} of ${c.pagesCount}', style: const pw.TextStyle(fontSize: 8)),
      ),
      build: (_) => [
        if (company.shopName.isNotEmpty)
          pw.Text(t(company.shopName), style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
        if (contact.isNotEmpty) pw.Text(t(contact), style: const pw.TextStyle(fontSize: 9)),
        pw.SizedBox(height: 10),
        pw.Text(
          t(periodTitle(r, monthly: monthly)),
          style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
        ),
        pw.Text(t('Made ${formatDate(DateTime.now())}'), style: const pw.TextStyle(fontSize: 8)),
        heading('Summary'),
        table(
          ['', 'Amount'],
          [
            ['Sales', '${s.saleCount}'],
            ['Sales total', _money(s.totalCents)],
            ['Discounts', _money(s.discountCents)],
            ['VAT included', _money(s.taxCents)],
            if (s.costCents != null) ['Gross profit', _money(s.totalCents - s.costCents!)],
            ['Given on credit', _money(r.credit.givenCents)],
            ['Credit collected', _money(r.credit.collectedCents)],
            ['Owed by customers now', _money(r.credit.outstandingCents)],
          ],
          right: {1},
        ),
        heading('Payments'),
        table(
          ['Method', 'Sales', 'Amount'],
          [
            for (final m in s.byMethod) [paymentLabel(m.method), '${m.count}', _money(m.amountCents)],
          ],
          right: {1, 2},
        ),
        heading('Day by day'),
        table(
          ['Day', 'Sales', 'Total'],
          [
            for (final d in r.days) [formatDate(d.day), '${d.saleCount}', _money(d.totalCents)],
          ],
          right: {1, 2},
        ),
        heading('Best sellers'),
        table(
          ['Product', 'Quantity', 'Revenue'],
          [
            for (final p in r.topProducts) [p.name, formatQty(p.qty), _money(p.revenueCents)],
          ],
          right: {1, 2},
        ),
        heading('Sales by staff'),
        table(
          ['Served by', 'Sales', 'Total'],
          [
            for (final g in r.byCashier) [g.name, '${g.saleCount}', _money(g.totalCents)],
          ],
          right: {1, 2},
        ),
        if (hours != null && hours.people.isNotEmpty) ...[
          heading('Worker hours'),
          table(
            ['Worker', 'Shifts', 'Hours'],
            [
              for (final p in hours.people) [p.name, '${p.shifts}', formatHours(p.seconds)],
            ],
            right: {1, 2},
          ),
        ],
      ],
    ),
  );
  return doc.save();
}
