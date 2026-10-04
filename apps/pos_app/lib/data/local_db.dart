import 'dart:convert';

import 'package:core/core.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'local_db.g.dart';

/// The till's copy of the catalog. Each product is kept as its API JSON; the
/// other columns are for searching, and the on-hand count, which syncs
/// separately and drops as the till sells.
class LocalProducts extends Table {
  TextColumn get id => text()();
  TextColumn get json => text()();
  TextColumn get nameKey => text()(); // lowercased name, for search
  TextColumn get skuKey => text()(); // lowercased SKU
  BoolColumn get active => boolean()();
  RealColumn get stockQty => real()();

  @override
  Set<Column> get primaryKey => {id};
}

class LocalBarcodes extends Table {
  TextColumn get code => text()();
  TextColumn get productId => text()();

  @override
  Set<Column> get primaryKey => {code};
}

class SyncState extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Sales completed at the till but not yet recorded by the server. A row is
/// removed once the server has the sale. A rejected sale stays, with the
/// reason, until someone retries it: a sale is never thrown away.
class OutboxSales extends Table {
  TextColumn get clientSaleId => text()();
  TextColumn get cashierId => text()();
  TextColumn get payload => text()(); // SaleDraft JSON
  IntColumn get totalCents => integer()();
  DateTimeColumn get createdAt => dateTime()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  BoolColumn get rejected => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {clientSaleId};
}

@DriftDatabase(tables: [LocalProducts, LocalBarcodes, SyncState, OutboxSales])
class LocalDb extends _$LocalDb {
  LocalDb(super.executor);

  /// SQLite on Android, iOS and Windows; SQLite compiled to WebAssembly on
  /// the web (`web/sqlite3.wasm` and `web/drift_worker.js`).
  factory LocalDb.open(String name) => LocalDb(
    driftDatabase(
      name: name,
      web: DriftWebOptions(sqlite3Wasm: Uri.parse('sqlite3.wasm'), driftWorker: Uri.parse('drift_worker.js')),
    ),
  );

  @override
  int get schemaVersion => 1;

  static const catalogCursorKey = 'catalog_cursor';
  static const lastSyncKey = 'last_sync';

  // Catalog ------------------------------------------------------------------

  Product _product(LocalProduct row) =>
      Product.fromJson({...jsonDecode(row.json) as Map<String, dynamic>, 'stock_qty': row.stockQty});

  LocalProductsCompanion _row(Product p, double stockQty) => LocalProductsCompanion.insert(
    id: p.id,
    json: jsonEncode(p.toJson()),
    nameKey: p.name.toLowerCase(),
    skuKey: p.sku.toLowerCase(),
    active: p.active,
    stockQty: stockQty,
  );

  Future<void> _putProduct(Product p, double stockQty) async {
    await (delete(localBarcodes)..where((b) => b.productId.equals(p.id))).go();
    await into(localProducts).insertOnConflictUpdate(_row(p, stockQty));
    for (final code in p.barcodes) {
      // A barcode moved from another product is taken over.
      await into(localBarcodes).insertOnConflictUpdate(LocalBarcodesCompanion.insert(code: code, productId: p.id));
    }
  }

  /// Applies a page of the catalog feed and stores its cursor in the same
  /// transaction, so an interrupted sync resumes where it stopped.
  Future<void> applyCatalog(List<CatalogChange> changes, String cursor) => transaction(() async {
    final pending = await _pendingQty();
    for (final c in changes) {
      final id = c.product.id;
      if (c.deleted) {
        await (delete(localBarcodes)..where((b) => b.productId.equals(id))).go();
        await (delete(localProducts)..where((p) => p.id.equals(id))).go();
      } else {
        await _putProduct(c.product, c.product.stockQty - (pending[id] ?? 0));
      }
    }
    await setValue(catalogCursorKey, cursor);
  });

  /// Adds or refreshes one product, e.g. one found online by barcode.
  Future<void> upsertProduct(Product p) async {
    final pending = await _pendingQty();
    await transaction(() => _putProduct(p, p.stockQty - (pending[p.id] ?? 0)));
  }

  /// Replaces on-hand counts with the server's, less what this till has sold
  /// but not uploaded yet.
  Future<void> applyStock(Map<String, double> onHand) => transaction(() async {
    final pending = await _pendingQty();
    final rows = await select(localProducts).get();
    await batch((b) {
      for (final r in rows) {
        final qty = (onHand[r.id] ?? 0) - (pending[r.id] ?? 0);
        if (qty != r.stockQty) {
          b.update(localProducts, LocalProductsCompanion(stockQty: Value(qty)), where: (p) => p.id.equals(r.id));
        }
      }
    });
  });

  /// Quantity per product in sales the server doesn't have yet.
  Future<Map<String, double>> _pendingQty() async {
    final out = <String, double>{};
    for (final row in await select(outboxSales).get()) {
      for (final line in SaleDraft.fromJson(jsonDecode(row.payload) as Map<String, dynamic>).items) {
        out[line.productId] = (out[line.productId] ?? 0) + line.qty;
      }
    }
    return out;
  }

  Future<int> productCount() async {
    final count = localProducts.id.count();
    return (await (selectOnly(localProducts)..addColumns([count])).getSingle()).read(count) ?? 0;
  }

  /// Products for sale matching [query] by name (contains), SKU or barcode
  /// (exact). Names starting with the query come first. Emits again whenever
  /// the catalog or stock changes.
  Stream<List<Product>> watchSellable(String query, {int limit = 200}) {
    final q = query.trim().toLowerCase();
    final rows = q.isEmpty
        ? (select(localProducts)
                ..where((p) => p.active)
                ..orderBy([(p) => OrderingTerm(expression: p.nameKey)])
                ..limit(limit))
              .watch()
        : customSelect(
            'SELECT * FROM local_products p WHERE p.active AND ('
            "  instr(p.name_key, ?1) > 0 OR p.sku_key = ?1"
            '  OR p.id IN (SELECT product_id FROM local_barcodes WHERE code = ?2))'
            ' ORDER BY (substr(p.name_key, 1, length(?1)) = ?1) DESC, p.name_key LIMIT ?3',
            variables: [Variable.withString(q), Variable.withString(query.trim()), Variable.withInt(limit)],
            readsFrom: {localProducts, localBarcodes},
          ).watch().map((rows) => rows.map((r) => localProducts.map(r.data)).toList());
    return rows.map((list) => list.map(_product).toList());
  }

  Future<List<Product>> searchSellable(String query) => watchSellable(query).first;

  /// The product with this barcode, active or not.
  Future<Product?> byBarcode(String code) async {
    final query = select(localProducts).join([
      innerJoin(localBarcodes, localBarcodes.productId.equalsExp(localProducts.id)),
    ])..where(localBarcodes.code.equals(code));
    final row = await query.getSingleOrNull();
    return row == null ? null : _product(row.readTable(localProducts));
  }

  // Outbox -------------------------------------------------------------------

  /// Saves a completed sale and takes its items off the local stock count,
  /// in one transaction. From here on the sale can't be lost.
  Future<void> enqueueSale(SaleDraft draft, {required String cashierId, required int totalCents}) =>
      transaction(() async {
        await into(outboxSales).insert(
          OutboxSalesCompanion.insert(
            clientSaleId: draft.clientSaleId,
            cashierId: cashierId,
            payload: jsonEncode(draft.toJson()),
            totalCents: totalCents,
            createdAt: draft.createdAt ?? DateTime.now(),
          ),
        );
        for (final line in draft.items) {
          await customUpdate(
            'UPDATE local_products SET stock_qty = stock_qty - ? WHERE id = ?',
            variables: [Variable.withReal(line.qty), Variable.withString(line.productId)],
            updates: {localProducts},
          );
        }
      });

  Stream<List<OutboxSale>> watchOutbox() =>
      (select(outboxSales)..orderBy([(s) => OrderingTerm(expression: s.createdAt)])).watch();

  /// The oldest sales waiting to upload, optionally only one cashier's.
  Future<List<OutboxSale>> pending({String? cashierId, int limit = 20}) {
    final q = select(outboxSales)
      ..where((s) => s.rejected.not())
      ..orderBy([(s) => OrderingTerm(expression: s.createdAt)])
      ..limit(limit);
    if (cashierId != null) q.where((s) => s.cashierId.equals(cashierId));
    return q.get();
  }

  Future<OutboxSale?> outboxSale(String clientSaleId) =>
      (select(outboxSales)..where((s) => s.clientSaleId.equals(clientSaleId))).getSingleOrNull();

  /// The server has these sales: forget them.
  Future<void> markUploaded(Iterable<String> ids) => (delete(outboxSales)..where((s) => s.clientSaleId.isIn(ids))).go();

  Future<void> markRejected(String id, String reason) => (update(outboxSales)..where((s) => s.clientSaleId.equals(id)))
      .write(OutboxSalesCompanion(rejected: const Value(true), lastError: Value(reason)));

  /// Records a failed upload attempt (network or server trouble).
  Future<void> markFailed(Iterable<String> ids, String error) => customUpdate(
    'UPDATE outbox_sales SET attempts = attempts + 1, last_error = ? '
    'WHERE client_sale_id IN (${List.filled(ids.length, '?').join(', ')})',
    variables: [Variable.withString(error), for (final id in ids) Variable.withString(id)],
    updates: {outboxSales},
  );

  /// Puts rejected sales back in the queue, e.g. after the problem was fixed
  /// on the server.
  Future<void> retryRejected() => (update(outboxSales)..where((s) => s.rejected)).write(
    const OutboxSalesCompanion(rejected: Value(false), lastError: Value(null), attempts: Value(0)),
  );

  // Key/value state ----------------------------------------------------------

  Future<String?> value(String key) async =>
      (await (select(syncState)..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  Future<void> setValue(String key, String value) =>
      into(syncState).insertOnConflictUpdate(SyncStateCompanion.insert(key: key, value: value));
}
