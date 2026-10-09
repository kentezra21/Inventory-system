import 'dart:convert';

import 'package:core/core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Sale sale({
    int receiptNo = 42,
    String status = 'completed',
    int? change,
    int discount = 0,
    String customerPhone = '',
    String itemName = 'Sugar 1kg',
  }) => Sale(
    id: 's1',
    clientSaleId: '9f3a61c2-1111-4abc-8def-000000000000',
    receiptNo: receiptNo,
    locationId: 'l',
    cashierId: 'u',
    cashierName: 'Grace W.',
    subtotalCents: 0,
    taxCents: 2759,
    discountCents: discount,
    totalCents: 20000 + 5000 - discount,
    status: status,
    needsReview: false,
    createdAt: DateTime(2026, 10, 6, 14, 5),
    itemCount: 3,
    changeCents: change,
    customerPhone: customerPhone,
    items: [
      SaleItem(productId: 'a', name: itemName, qty: 2, unitPriceCents: 10000, taxRateBp: 1600, lineTotalCents: 20000),
      const SaleItem(
        productId: 'b',
        name: 'Fresh milk 500ml',
        qty: 1,
        unitPriceCents: 5000,
        taxRateBp: 0,
        lineTotalCents: 5000,
      ),
    ],
    payments: [Payment(method: PaymentMethod.cash, amountCents: 25000 - discount)],
  );

  const header = ReceiptHeader(
    shopName: 'Mama Njeri Supermarket',
    address: 'Moi Avenue\nNairobi',
    phone: '0712 345 678',
    taxPin: 'P051234567X',
    footer: 'Goods once sold are not returnable',
  );

  group('wrapping', () {
    test('wraps at spaces and splits long words', () {
      expect(wrapText('one two three', 7), ['one two', 'three']);
      expect(wrapText('abcdefghij', 4), ['abcd', 'efgh', 'ij']);
      expect(wrapText('', 10), ['']);
    });

    test('two columns right-align and wrap the left side', () {
      expect(twoColumns('Total', '10.00', 16), ['Total      10.00']);
      final lines = twoColumns('A very long product description', '1,000.00', 20);
      expect(lines.last.endsWith('1,000.00'), isTrue);
      expect(lines.every((l) => l.length <= 20), isTrue);
    });
  });

  group('layout', () {
    for (final columns in [32, 48]) {
      test('fits every line in $columns columns', () {
        final lines = layoutReceipt(
          sale(
            itemName: 'Extra long product name that cannot fit on a single receipt line',
            customerPhone: '0712345678',
          ),
          header,
          columns: columns,
        );
        for (final l in lines) {
          expect(l.text.length, lessThanOrEqualTo(l.large ? columns ~/ 2 : columns), reason: l.text);
        }
      });
    }

    test('has the header, items, totals, VAT and footer', () {
      final text = layoutReceipt(sale(), header).map((l) => l.text).join('\n');
      expect(text, contains('Mama Njeri'));
      expect(text, contains('Moi Avenue'));
      expect(text, contains('Tel: 0712 345 678'));
      expect(text, contains('Tax no: P051234567X'));
      expect(text, contains('SALES RECEIPT #42'));
      expect(text, contains('Served by: Grace W.'));
      expect(text, contains('  2 x 100.00'));
      expect(text, contains('VAT 16% included'));
      expect(text, contains('27.59'));
      expect(text, contains('VAT exempt items'));
      expect(text, contains('Goods once sold are not\nreturnable'));
      expect(text, contains('Prices include VAT'));
      expect(text, isNot(contains('COPY')));
    });

    test('a total line is bold and right-aligned', () {
      final total = layoutReceipt(sale(), header).firstWhere((l) => l.text.startsWith('TOTAL'));
      expect(total.bold, isTrue);
      expect(total.text, endsWith('250.00'));
      expect(total.text.length, 32);
    });

    test('shows cash handed over and change on a new sale only', () {
      final fresh = layoutReceipt(sale(change: 5000), header).map((l) => l.text).toList();
      expect(fresh.any((l) => l.startsWith('Cash') && l.endsWith('300.00')), isTrue);
      expect(fresh.any((l) => l.startsWith('Change') && l.endsWith('50.00')), isTrue);

      final copy = layoutReceipt(sale(change: 5000), header, copy: true).map((l) => l.text).toList();
      expect(copy, contains('COPY'));
      expect(copy.any((l) => l.startsWith('Change')), isFalse);
      expect(copy.any((l) => l.startsWith('Cash') && l.endsWith('250.00')), isTrue);
    });

    test('shows the discount', () {
      final text = layoutReceipt(sale(discount: 1000), header).map((l) => l.text).join('\n');
      expect(text, contains('Subtotal'));
      expect(text, contains('-10.00'));
    });

    test('a sale not uploaded yet prints the till reference', () {
      final text = layoutReceipt(sale(status: Sale.pendingStatus, receiptNo: 0), header).map((l) => l.text).join('\n');
      expect(text, contains('Ref 9F3A61C2'));
      expect(text, isNot(contains('#0')));
    });

    test('without a header it still prints and thanks the customer', () {
      final lines = layoutReceipt(sale(), const ReceiptHeader());
      expect(lines.first.text, 'SALES RECEIPT #42');
      expect(lines.map((l) => l.text), contains(ReceiptHeader.defaultFooter));
    });
  });

  group('ESC/POS', () {
    test('starts with init, styles lines, cuts each copy and opens the drawer once', () {
      final bytes = receiptToEscPos(
        const [ReceiptLine('Hi', align: ReceiptAlign.center, bold: true, large: true)],
        copies: 2,
        openDrawer: true,
      );
      expect(bytes.sublist(0, 2), [0x1b, 0x40]);
      final line = [0x1b, 0x61, 1, 0x1b, 0x45, 1, 0x1d, 0x21, 0x11, 0x48, 0x69, 0x0a];
      expect(_count(bytes, line), 2);
      expect(_count(bytes, [0x1d, 0x56, 0x42, 0x00]), 2);
      expect(_count(bytes, [0x1b, 0x70, 0x00, 0x19, 0xfa]), 1);
    });

    test('no drawer kick unless asked', () {
      final bytes = receiptToEscPos(const [ReceiptLine('x')]);
      expect(_count(bytes, [0x1b, 0x70]), 0);
    });

    test('replaces characters printers cannot show', () {
      expect(ascii.decode(asciiBytes('2 × 50 − 5 · Café “ok” 😀')), '2 x 50 - 5 - Cafe "ok" ?');
    });

    test('test page fits the paper', () {
      for (final columns in [32, 48]) {
        for (final l in testPage(columns: columns, shopName: 'Mama Njeri', printerName: 'XP-58')) {
          expect(l.text.length, lessThanOrEqualTo(l.large ? columns ~/ 2 : columns));
        }
      }
    });
  });

  test('renders a PDF on a paper roll', () async {
    for (final paper in [58, 80]) {
      final bytes = await receiptPdf(layoutReceipt(sale(), header, columns: columnsFor(paper)), paperMm: paper);
      expect(ascii.decode(bytes.sublist(0, 4)), '%PDF');
    }
  });

  test('receipt header round-trips JSON', () {
    final back = ReceiptHeader.fromJson(header.toJson());
    expect(back.toJson(), header.toJson());
  });

  test('demo backend keeps the receipt header', () async {
    final demo = DemoBackend(latency: Duration.zero);
    final sessions = SessionStore(InMemoryTokenStorage());
    final client = ApiClient(
      baseUrl: 'http://demo',
      sessions: sessions,
      dio: Dio()..httpClientAdapter = demo,
      plainDio: Dio()..httpClientAdapter = demo,
    );
    await sessions.save(await AuthApi(client.dio).login('manager@shop.com', 'x'));
    final api = SettingsApi(client.dio);
    expect((await api.receipt()).shopName, isNotEmpty);
    await api.saveReceipt(const ReceiptHeader(shopName: ' Duka Bora ', footer: 'Karibu tena'));
    expect((await api.receipt()).shopName, 'Duka Bora');
    expect((await api.receipt()).footer, 'Karibu tena');
  });
}

int _count(List<int> haystack, List<int> needle) {
  var n = 0;
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var ok = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        ok = false;
        break;
      }
    }
    if (ok) n++;
  }
  return n;
}
