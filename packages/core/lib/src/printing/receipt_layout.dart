import '../models/sale.dart';
import '../money.dart';
import '../units.dart';
import '../ui/receipt_view.dart' show formatDate, formatTime, vatBreakdown;

/// The company information a shop prints at the top of its receipts, and
/// the footer. Set by a manager in the Inventory app (Pro); every till
/// prints the same.
class ReceiptHeader {
  const ReceiptHeader({
    this.shopName = '',
    this.address = '',
    this.phone = '',
    this.email = '',
    this.website = '',
    this.taxPin = '',
    this.footer = '',
  });

  factory ReceiptHeader.fromJson(Map<String, dynamic> json) => ReceiptHeader(
    shopName: json['shop_name'] as String? ?? '',
    address: json['address'] as String? ?? '',
    phone: json['phone'] as String? ?? '',
    email: json['email'] as String? ?? '',
    website: json['website'] as String? ?? '',
    taxPin: json['tax_pin'] as String? ?? '',
    footer: json['footer'] as String? ?? '',
  );

  /// The company's name.
  final String shopName;

  /// May span several lines.
  final String address;
  final String phone;
  final String email;
  final String website;

  /// The shop's tax or VAT registration number (in Kenya, the KRA PIN),
  /// printed as "Tax no: ...".
  final String taxPin;

  /// Printed at the bottom, e.g. "Goods once sold are not returnable". May
  /// span several lines. Empty prints a thank-you.
  final String footer;

  static const defaultFooter = 'Thank you for shopping with us';

  Map<String, dynamic> toJson() => {
    'shop_name': shopName,
    'address': address,
    'phone': phone,
    'email': email,
    'website': website,
    'tax_pin': taxPin,
    'footer': footer,
  };
}

enum ReceiptAlign { left, center, right }

/// One printed line. [large] text is double width and height, so it fits
/// half as many characters; the layout already accounts for that.
class ReceiptLine {
  const ReceiptLine(this.text, {this.align = ReceiptAlign.left, this.bold = false, this.large = false});

  final String text;
  final ReceiptAlign align;
  final bool bold;
  final bool large;

  @override
  String toString() => text;
}

/// Characters per line for a paper width: 32 on 58 mm rolls, 48 on 80 mm.
int columnsFor(int paperMm) => paperMm >= 80 ? 48 : 32;

/// Lays a sale out as fixed-width text lines for a receipt printer.
///
/// [copy] marks a reprint: it says COPY and leaves out the change given.
/// A sale not uploaded yet has no receipt number, so it prints the till's
/// reference for it instead.
List<ReceiptLine> layoutReceipt(Sale sale, ReceiptHeader header, {int columns = 32, bool copy = false}) {
  final out = <ReceiptLine>[];
  void center(String text, {bool bold = false, bool large = false}) {
    for (final l in wrapText(text, large ? columns ~/ 2 : columns)) {
      out.add(ReceiptLine(l, align: ReceiptAlign.center, bold: bold, large: large));
    }
  }

  void pair(String left, String right, {bool bold = false}) {
    for (final l in twoColumns(left, right, columns)) {
      out.add(ReceiptLine(l, bold: bold));
    }
  }

  void divider() => out.add(ReceiptLine('-' * columns));

  if (header.shopName.trim().isNotEmpty) center(header.shopName.trim(), bold: true, large: true);
  for (final l in header.address.split('\n')) {
    if (l.trim().isNotEmpty) center(l.trim());
  }
  if (header.phone.trim().isNotEmpty) center('Tel: ${header.phone.trim()}');
  if (header.email.trim().isNotEmpty) center(header.email.trim());
  if (header.website.trim().isNotEmpty) center(header.website.trim());
  if (header.taxPin.trim().isNotEmpty) center('Tax no: ${header.taxPin.trim()}');
  if (out.isNotEmpty) out.add(const ReceiptLine(''));

  if (copy) {
    center('COPY', bold: true, large: true);
    out.add(const ReceiptLine(''));
  }
  if (sale.isPending) {
    center('SALES RECEIPT', bold: true);
    center('Ref ${offlineRef(sale)} (not uploaded yet)');
  } else {
    center('SALES RECEIPT #${sale.receiptNo}', bold: true);
  }
  pair('${formatDate(sale.createdAt)} ${formatTime(sale.createdAt)}', '');
  pair('Served by: ${sale.cashierName}', '');
  final customer = [sale.customerName, sale.customerPhone].where((s) => s.isNotEmpty).join(', ');
  if (customer.isNotEmpty) pair('Customer: $customer', '');
  divider();

  for (final i in sale.items) {
    for (final l in wrapText(i.name, columns)) {
      out.add(ReceiptLine(l));
    }
    pair('  ${formatQtyIn(i.qty, i.unit)} x ${formatCents(i.unitPriceCents)}', formatCents(i.lineTotalCents));
  }
  divider();

  if (sale.discountCents > 0) {
    pair('Subtotal', formatCents(sale.grossCents));
    pair('Discount', '-${formatCents(sale.discountCents)}');
  }
  pair('TOTAL', formatCents(sale.totalCents), bold: true);
  for (final v in vatBreakdown(sale)) {
    if (v.rateBp == 0) {
      pair('VAT exempt items', formatCents(v.salesCents));
    } else {
      pair('VAT ${v.rateLabel} included', formatCents(v.taxCents));
    }
  }
  out.add(const ReceiptLine(''));

  final change = copy ? 0 : (sale.changeCents ?? 0);
  var changeShown = false;
  for (final p in sale.payments) {
    final label = p.reference.isEmpty ? paymentLabel(p.method) : '${paymentLabel(p.method)} ${p.reference}';
    if (p.method == PaymentMethod.cash && change > 0 && !changeShown) {
      // Recorded cash is net of change; the customer handed over more.
      pair(label, formatCents(p.amountCents + change));
      pair('Change', formatCents(change), bold: true);
      changeShown = true;
    } else {
      pair(label, formatCents(p.amountCents));
    }
  }
  if (sale.onCredit) {
    // Paid off since: on a reprint, each payment and what's still owed.
    for (final c in sale.creditPayments) {
      pair('Paid ${formatDate(c.createdAt)} (${paymentLabel(c.method)})', formatCents(c.amountCents));
    }
    pair(sale.balanceCents > 0 ? 'BALANCE DUE' : 'PAID IN FULL', formatCents(sale.balanceCents), bold: true);
  }
  divider();

  final footer = header.footer.trim().isEmpty ? ReceiptHeader.defaultFooter : header.footer.trim();
  for (final l in footer.split('\n')) {
    if (l.trim().isNotEmpty) center(l.trim());
  }
  center('Prices include VAT');
  return out;
}

/// A short, readable reference for a sale saved on the till before upload.
String offlineRef(Sale sale) {
  final id = sale.clientSaleId.replaceAll('-', '').toUpperCase();
  return id.length > 8 ? id.substring(0, 8) : id;
}

String paymentLabel(PaymentMethod m) => switch (m) {
  PaymentMethod.cash => 'Cash',
  PaymentMethod.card => 'Card',
  PaymentMethod.mobile => 'Mobile money',
  PaymentMethod.other => 'Other',
  PaymentMethod.credit => 'On credit',
};

/// "Unpaid", "Partly paid" or "Paid".
String paymentStatusLabel(PaymentStatus s) => switch (s) {
  PaymentStatus.unpaid => 'Unpaid',
  PaymentStatus.partial => 'Partly paid',
  PaymentStatus.paid => 'Paid',
};

/// Breaks [text] into lines of at most [width] characters, at spaces where
/// possible.
List<String> wrapText(String text, int width) {
  final words = text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final lines = <String>[];
  var line = '';
  for (var w in words) {
    while (w.length > width) {
      if (line.isNotEmpty) {
        lines.add(line);
        line = '';
      }
      lines.add(w.substring(0, width));
      w = w.substring(width);
    }
    if (w.isEmpty) continue;
    if (line.isEmpty) {
      line = w;
    } else if (line.length + 1 + w.length <= width) {
      line = '$line $w';
    } else {
      lines.add(line);
      line = w;
    }
  }
  if (line.isNotEmpty || lines.isEmpty) lines.add(line);
  return lines;
}

/// [left] and [right] on one line, right-aligned to [width]. A long [left]
/// wraps, with [right] on its last line.
List<String> twoColumns(String left, String right, int width) {
  if (right.isEmpty) return wrapText(left, width);
  final room = width - right.length - 1;
  final indent = ' ' * (left.length - left.trimLeft().length);
  final lines = [for (final l in wrapText(left, (room < 8 ? width : room) - indent.length)) '$indent$l'];
  final last = lines.removeLast();
  if (last.length + 1 + right.length <= width) {
    lines.add(last + ' ' * (width - last.length - right.length) + right);
  } else {
    lines
      ..add(last)
      ..add(right.padLeft(width));
  }
  return lines;
}
