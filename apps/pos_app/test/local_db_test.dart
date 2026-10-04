import 'package:core/core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/data/local_db.dart';

Product _product(String id, {String? name, List<String> barcodes = const [], double stock = 10, bool active = true}) =>
    Product(
      id: id,
      sku: 'SKU-$id',
      name: name ?? 'Item $id',
      description: '',
      categoryId: null,
      priceCents: 1000,
      costCents: 500,
      taxRateBp: 1600,
      trackStock: true,
      active: active,
      barcodes: barcodes,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      stockQty: stock,
    );

SaleDraft _sale(String id, String productId, double qty) => SaleDraft(
  clientSaleId: id,
  cashierId: 'cashier-1',
  createdAt: DateTime(2026, 10, 4, 12),
  items: [SaleLineDraft.snapshot(_product(productId), qty)],
  payments: const [Payment(method: PaymentMethod.cash, amountCents: 1000)],
);

void main() {
  late LocalDb db;
  setUp(() => db = LocalDb(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('catalog changes add, update, move barcodes and delete', () async {
    await db.applyCatalog([
      CatalogChange(_product('a', name: 'Milk 500ml', barcodes: ['111'])),
      CatalogChange(_product('b', name: 'Bread', barcodes: ['222'])),
      CatalogChange(_product('c', name: 'Old stock', active: false)),
    ], 'cursor-1');
    expect(await db.value(LocalDb.catalogCursorKey), 'cursor-1');
    expect((await db.byBarcode('111'))?.name, 'Milk 500ml');
    expect((await db.searchSellable('')).map((p) => p.id), ['b', 'a'], reason: 'inactive products are not for sale');

    // Barcode 111 moves to bread; milk is deleted.
    await db.applyCatalog([
      CatalogChange(_product('b', name: 'Bread', barcodes: ['111', '222'])),
      CatalogChange(_product('a'), deleted: true),
    ], 'cursor-2');
    expect((await db.byBarcode('111'))?.id, 'b');
    expect(await db.productCount(), 2);
    expect(await db.value(LocalDb.catalogCursorKey), 'cursor-2');
  });

  test('search matches names anywhere, SKUs and barcodes exactly, prefixes first', () async {
    await db.applyCatalog([
      CatalogChange(_product('a', name: 'Fresh Milk', barcodes: ['4800016644290'])),
      CatalogChange(_product('b', name: 'Milk Powder')),
      CatalogChange(_product('c', name: 'Sugar 1kg')),
    ], 'c1');
    expect((await db.searchSellable('milk')).map((p) => p.id), ['b', 'a']);
    expect((await db.searchSellable('sku-c')).map((p) => p.id), ['c']);
    expect((await db.searchSellable('4800016644290')).map((p) => p.id), ['a']);
    expect(await db.searchSellable('100%_'), isEmpty, reason: 'LIKE wildcards are matched literally');
  });

  test('sales wait in the outbox and count against local stock', () async {
    await db.applyCatalog([CatalogChange(_product('a', stock: 10))], 'c1');
    await db.enqueueSale(_sale('s1', 'a', 3), cashierId: 'cashier-1', totalCents: 3000);
    expect((await db.searchSellable('')).single.stockQty, 7);

    // The server still says 10 (it hasn't seen the sale): keep showing 7.
    await db.applyStock({'a': 10});
    expect((await db.searchSellable('')).single.stockQty, 7);
    await db.applyCatalog([CatalogChange(_product('a', stock: 10))], 'c2');
    expect((await db.searchSellable('')).single.stockQty, 7);

    expect((await db.pending()).map((s) => s.clientSaleId), ['s1']);
    expect(await db.pending(cashierId: 'someone-else'), isEmpty);

    // Uploaded: the server's count now includes it.
    await db.markUploaded(['s1']);
    await db.applyStock({'a': 7});
    expect((await db.searchSellable('')).single.stockQty, 7);
    expect(await db.pending(), isEmpty);
  });

  test('rejected sales are kept until retried', () async {
    await db.enqueueSale(_sale('s1', 'a', 1), cashierId: 'cashier-1', totalCents: 1000);
    await db.markFailed(['s1'], 'Cannot reach the server');
    await db.markRejected('s1', 'location not found');
    expect(await db.pending(), isEmpty);
    final row = (await db.watchOutbox().first).single;
    expect((row.rejected, row.lastError, row.attempts), (true, 'location not found', 1));

    await db.retryRejected();
    expect((await db.pending()).single.rejected, isFalse);
  });
}
