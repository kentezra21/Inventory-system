import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/sync.dart';

/// Sellable products matching the search text ('' lists everything), from
/// the till's own copy of the catalog so it works offline. Name matches that
/// start with the text come first.
final sellableProductsProvider = StreamProvider.autoDispose.family<List<Product>, String>(
  (ref, query) => ref.watch(localDbProvider).watchSellable(query),
);

/// Searchable grid of product tiles; tapping a tile calls [onPick]. Pass a
/// [search] controller to fill the search box from elsewhere (for example
/// when a typed name in the scan box matches several products).
class ProductPicker extends ConsumerStatefulWidget {
  const ProductPicker({super.key, required this.onPick, this.search, this.padding = EdgeInsets.zero});

  final ValueChanged<Product> onPick;
  final TextEditingController? search;
  final EdgeInsets padding;

  @override
  ConsumerState<ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends ConsumerState<ProductPicker> {
  late final TextEditingController _search = widget.search ?? TextEditingController();

  @override
  void initState() {
    super.initState();
    _search.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _search.removeListener(_changed);
    if (widget.search == null) _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim();
    final products = ref.watch(sellableProductsProvider(query));
    final sync = ref.watch(syncProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(widget.padding.left, 0, widget.padding.right, 12),
          child: TextField(
            controller: _search,
            decoration: InputDecoration(
              hintText: 'Search by name, e.g. “mil”',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(tooltip: 'Clear', icon: const Icon(Icons.close, size: 18), onPressed: _search.clear),
            ),
          ),
        ),
        Expanded(
          child: switch (products) {
            AsyncData(:final value) when value.isEmpty && query.isEmpty && !sync.catalogReady =>
              sync.syncing || sync.error == null
                  ? const EmptyState(icon: Icons.cloud_download_outlined, title: 'Downloading products…')
                  : EmptyState(
                      icon: Icons.cloud_off_outlined,
                      title: 'Couldn’t download products',
                      message: sync.error,
                      action: OutlinedButton(
                        onPressed: () => ref.read(syncProvider.notifier).sync(),
                        child: const Text('Try again'),
                      ),
                    ),
            AsyncData(:final value) when value.isEmpty => EmptyState(
              icon: Icons.search_off,
              title: query.isEmpty ? 'No products for sale' : 'No matches for “$query”',
              message: query.isEmpty ? 'Add products in the Inventory app.' : null,
            ),
            AsyncData(:final value) => GridView.builder(
              padding: EdgeInsets.fromLTRB(widget.padding.left, 0, widget.padding.right, widget.padding.bottom),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 180,
                mainAxisExtent: 136,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              itemCount: value.length,
              itemBuilder: (context, i) => _ProductTile(product: value[i], onTap: () => widget.onPick(value[i])),
            ),
            AsyncError(:final error) => EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn’t load products',
              message: '$error',
            ),
            _ => const Center(child: CircularProgressIndicator()),
          },
        ),
      ],
    );
  }
}

/// "12 left" badge, amber when low and red when out.
class StockBadge extends StatelessWidget {
  const StockBadge({super.key, required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    if (!product.trackStock) return const SizedBox.shrink();
    final qty = formatQtyIn(product.stockQty, product.unit);
    return switch (product.stockStatus) {
      StockStatus.out => const StatusPill('Out', tone: PillTone.danger),
      StockStatus.low => StatusPill('$qty left', tone: PillTone.warning),
      StockStatus.inStock => StatusPill('$qty left'),
    };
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
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ProductAvatar(product: product, size: 36),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.topRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: StockBadge(product: product),
                      ),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Text(product.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text(
                isMeasured(product.unit)
                    ? '${formatCents(product.priceCents)} ${perUnit(product.unit)}'
                    : formatCents(product.priceCents),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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
