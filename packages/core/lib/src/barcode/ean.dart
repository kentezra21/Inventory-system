import 'dart:math';

/// The GS1 check digit (EAN-8, UPC-A, EAN-13) for [digits], the code without
/// its last digit: weights 3, 1, 3, … from the right.
int gs1CheckDigit(String digits) {
  var sum = 0;
  for (var i = 0; i < digits.length; i++) {
    final d = digits.codeUnitAt(digits.length - 1 - i) - 0x30;
    sum += i.isEven ? d * 3 : d;
  }
  return (10 - sum % 10) % 10;
}

/// The kinds of barcode NK Flow prints.
enum BarcodeKind {
  ean13('EAN-13'),
  upcA('UPC-A'),
  ean8('EAN-8'),

  /// Any other code (letters, other lengths), printed as Code 128.
  code128('Code 128');

  const BarcodeKind(this.label);
  final String label;
}

/// How [code] prints: as the shop barcode it already is (EAN-13, UPC-A,
/// EAN-8, when its check digit is right), otherwise as Code 128, which takes
/// any text, so every code a product has can go on a label.
BarcodeKind barcodeKindOf(String code) {
  if (RegExp(r'^\d+$').hasMatch(code)) {
    final valid = gs1CheckDigit(code.substring(0, code.length - 1)) == code.codeUnitAt(code.length - 1) - 0x30;
    if (valid) {
      switch (code.length) {
        case 13:
          return BarcodeKind.ean13;
        case 12:
          return BarcodeKind.upcA;
        case 8:
          return BarcodeKind.ean8;
      }
    }
  }
  return BarcodeKind.code128;
}

/// A new EAN-13 for a product that has no barcode of its own. It starts with
/// 20: GS1 keeps 20–29 for codes used inside one shop, so it never matches a
/// manufacturer's barcode. Check it isn't already in use before saving it.
String generateStoreBarcode([Random? random]) {
  final r = random ?? Random.secure();
  final body = '20${List.generate(10, (_) => r.nextInt(10)).join()}';
  return '$body${gs1CheckDigit(body)}';
}
