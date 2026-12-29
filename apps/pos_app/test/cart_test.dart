import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/sale/cart.dart';

Product _product(String id, int priceCents, {int taxBp = 1600, String unit = 'pcs'}) => Product(
  id: id,
  unit: unit,
  sku: 'SKU-$id',
  name: 'Item $id',
  description: '',
  categoryId: null,
  priceCents: priceCents,
  costCents: 0,
  taxRateBp: taxBp,
  trackStock: true,
  active: true,
  barcodes: const [],
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  test('scanning the same product twice increments its quantity', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final cart = container.read(cartProvider.notifier);

    cart.add(_product('a', 11600));
    cart.add(_product('a', 11600));
    cart.add(_product('b', 500, taxBp: 0));

    final lines = container.read(cartProvider);
    expect(lines.map((l) => (l.product.id, l.qty)), [('a', 2), ('b', 1)]);
    expect(cartTotalCents(lines), 23700);
    expect(cartTaxCents(lines), 3200); // 16% included in 232.00
  });

  test('setting quantity to zero removes the line', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final cart = container.read(cartProvider.notifier)..add(_product('a', 100));

    cart.setQty('a', 0);

    expect(container.read(cartProvider), isEmpty);
  });

  test('sale totals match the server: discount spread by value, tax taken out after', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(cartProvider.notifier)
      ..add(_product('milk', 11600))
      ..add(_product('milk', 11600))
      ..add(_product('bag', 500, taxBp: 0));
    final t = SaleTotals.of(container.read(cartProvider), discountCents: 2370);
    // Same case as the Go test TestCreateSaleDeductsStockAndIsIdempotent.
    expect((t.grossCents, t.totalCents, t.taxCents), (23700, 21330, 2880));
  });

  test('cable sold by the metre: decimal amounts priced the way the server does', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final cart = container.read(cartProvider.notifier);
    final cable = _product('cable', 8550, unit: 'm');

    cart.add(cable, qty: 2.35);
    var lines = container.read(cartProvider);
    expect(lines.single.qty, 2.35);
    expect(lines.single.lineTotalCents, 20093, reason: '85.50 x 2.35 = 200.925, rounded half up');

    cart.add(cable, qty: 0.5);
    lines = container.read(cartProvider);
    expect(lines.single.qty, 2.85, reason: 'the same cable merges into one line');

    cart.setQty('cable', 1.23456);
    lines = container.read(cartProvider);
    expect(lines.single.qty, 1.235, reason: 'amounts keep 3 decimals, like the server');

    cart.add(_product('bolt', 500, taxBp: 0));
    cart.add(_product('bolt', 500, taxBp: 0));
    lines = container.read(cartProvider);
    expect(cartItemCount(lines), 3, reason: 'the cable counts once, each bolt counts');
  });
}
