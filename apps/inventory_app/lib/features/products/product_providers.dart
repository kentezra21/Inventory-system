import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Catalog search results, keyed by the search text ('' lists everything).
/// The API caps a page at 200; pagination comes with the Inventory MVP.
final productListProvider = FutureProvider.autoDispose.family<List<Product>, String>(
  (ref, query) => ref.watch(productsApiProvider).list(query: query, limit: 200),
);

final productProvider = FutureProvider.autoDispose.family<Product, String>(
  (ref, id) => ref.watch(productsApiProvider).get(id),
);

/// Refreshes every cached product view after a change.
void invalidateProducts(WidgetRef ref) {
  ref.invalidate(productListProvider);
  ref.invalidate(productProvider);
}
