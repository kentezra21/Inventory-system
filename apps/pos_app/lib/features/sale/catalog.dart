import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Sellable products matching the search text ('' lists everything).
final sellableProductsProvider = FutureProvider.autoDispose.family<List<Product>, String>((ref, query) async {
  final items = await ref.watch(productsApiProvider).list(query: query, limit: 200);
  return items.where((p) => p.active).toList();
});

/// Searchable grid of product tiles; tapping a tile calls [onPick].
class ProductPicker extends ConsumerStatefulWidget {
  const ProductPicker({super.key, required this.onPick, this.padding = EdgeInsets.zero});

  final ValueChanged<Product> onPick;
  final EdgeInsets padding;

  @override
  ConsumerState<ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends ConsumerState<ProductPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(sellableProductsProvider(_query));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(widget.padding.left, 0, widget.padding.right, 12),
          child: TextField(
            onChanged: (v) => setState(() => _query = v.trim()),
            decoration: const InputDecoration(hintText: 'Search products', prefixIcon: Icon(Icons.search, size: 20)),
          ),
        ),
        Expanded(
          child: switch (products) {
            AsyncData(:final value) when value.isEmpty => EmptyState(
              icon: Icons.search_off,
              title: _query.isEmpty ? 'No products for sale' : 'No matches for “$_query”',
              message: _query.isEmpty ? 'Add products in the Inventory app.' : null,
            ),
            AsyncData(:final value) => GridView.builder(
              padding: EdgeInsets.fromLTRB(widget.padding.left, 0, widget.padding.right, widget.padding.bottom),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 180,
                mainAxisExtent: 128,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              itemCount: value.length,
              itemBuilder: (context, i) => _ProductTile(product: value[i], onTap: () => widget.onPick(value[i])),
            ),
            AsyncError(:final error) => EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn’t load products',
              message: error is ApiException ? error.message : '$error',
              action: OutlinedButton(
                onPressed: () => ref.invalidate(sellableProductsProvider(_query)),
                child: const Text('Try again'),
              ),
            ),
            _ => const Center(child: CircularProgressIndicator()),
          },
        ),
      ],
    );
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile({required this.product, required this.onTap});

  final Product product;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ProductAvatar(product: product, size: 36),
              const Spacer(),
              Text(product.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text(
                formatCents(product.priceCents),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
