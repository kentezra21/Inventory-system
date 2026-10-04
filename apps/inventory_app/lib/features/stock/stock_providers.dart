import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../products/product_providers.dart';

/// Stock levels at the default location, keyed by (search text, filter).
final stockLevelsProvider = FutureProvider.autoDispose.family<StockLevels, (String, StockFilter)>(
  (ref, key) => ref.watch(inventoryApiProvider).levels(query: key.$1, filter: key.$2),
);

/// Recent movements for one product, newest first.
final productMovementsProvider = FutureProvider.autoDispose.family<List<StockMovement>, String>(
  (ref, productId) => ref.watch(inventoryApiProvider).movements(productId: productId, limit: 20),
);

final locationsProvider = FutureProvider<List<Location>>((ref) => ref.watch(inventoryApiProvider).locations());

/// Refreshes every product and stock view after stock changes.
void invalidateStock(WidgetRef ref) {
  invalidateProducts(ref);
  ref.invalidate(stockLevelsProvider);
  ref.invalidate(productMovementsProvider);
}
