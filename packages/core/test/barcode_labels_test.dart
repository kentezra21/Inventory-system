import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('check digits match real barcodes', () {
    expect(gs1CheckDigit('480001664429'), 0); // EAN-13 4800016644290
    expect(gs1CheckDigit('03600029145'), 2); // UPC-A 036000291452
    expect(gs1CheckDigit('9638507'), 4); // EAN-8 96385074
  });

  test('barcodeKindOf picks the symbology', () {
    expect(barcodeKindOf('4800016644290'), BarcodeKind.ean13);
    expect(barcodeKindOf('4800016644291'), BarcodeKind.code128); // wrong check digit
    expect(barcodeKindOf('036000291452'), BarcodeKind.upcA);
    expect(barcodeKindOf('96385074'), BarcodeKind.ean8);
    expect(barcodeKindOf('MILK-500'), BarcodeKind.code128);
  });

  test('generated codes are valid in-store EAN-13s', () {
    final r = Random(1);
    for (var i = 0; i < 50; i++) {
      final code = generateStoreBarcode(r);
      expect(code, hasLength(13));
      expect(code, startsWith('20'));
      expect(barcodeKindOf(code), BarcodeKind.ean13);
    }
  });

  test('labels render on sheets and rolls', () async {
    final labels = [
      for (var i = 0; i < 30; i++)
        BarcodeLabel(name: 'Sugar 1kg №$i', code: i.isEven ? '4800016644290' : 'SUG-$i', price: '165.00'),
    ];
    for (final f in [...LabelFormat.sheets, ...LabelFormat.rolls]) {
      final pdf = await barcodeLabelsPdf(labels, f, skip: 3);
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-', reason: f.name);
    }
  });
}
