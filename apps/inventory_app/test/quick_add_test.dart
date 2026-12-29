import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_app/features/stock/quick_add_dialog.dart';

void main() {
  test('a quick SKU from the name and the end of the barcode', () {
    expect(quickSku('Copper cable 2.5mm', '2012345678906'), 'COP-CAB-2-8906');
    expect(quickSku('Bolt M8 x 50', ''), matches(RegExp(r'^BOL-M8-X-\d{4}$')));
    expect(quickSku('  ', '', Random(1)), matches(RegExp(r'^ITEM-\d{4}$')));
  });
}
