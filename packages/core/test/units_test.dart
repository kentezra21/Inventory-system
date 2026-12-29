import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pieces stay bare numbers, measures show their unit', () {
    expect(formatQtyIn(3, 'pcs'), '3');
    expect(formatQtyIn(2.5, 'm'), '2.5 m');
    expect(formatQtyIn(0.75, 'kg'), '0.75 kg');
    expect(formatQtyIn(4, 'l'), '4 L');
    expect(isMeasured('pcs'), isFalse);
    expect(isMeasured('cm'), isTrue);
    expect(perUnit('pcs'), 'each');
    expect(perUnit('m'), 'per m');
    expect(unitLabel('pcs'), 'Piece');
    expect(unitLabel('m'), 'Metre (m)');
    expect(unitCodes, ['pcs', 'm', 'cm', 'mm', 'kg', 'g', 'l', 'ml']);
  });

  test('products and sale lines without a unit are pieces', () {
    final p = Product.fromJson({
      'id': 'p1',
      'sku': 'A',
      'name': 'Old product',
      'description': '',
      'category_id': null,
      'price_cents': 100,
      'cost_cents': 0,
      'tax_rate_bp': 0,
      'track_stock': true,
      'active': true,
      'barcodes': <String>[],
      'created_at': '2026-01-01T00:00:00Z',
      'updated_at': '2026-01-01T00:00:00Z',
    });
    expect(p.unit, 'pcs');
    final i = SaleItem.fromJson({
      'product_id': 'p1',
      'name': 'Cable',
      'qty': 2.5,
      'unit': 'm',
      'unit_price_cents': 8500,
      'tax_rate_bp': 0,
      'line_total_cents': 21250,
    });
    expect(i.unit, 'm');
  });
}
