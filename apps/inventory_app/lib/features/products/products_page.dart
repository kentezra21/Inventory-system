import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ui/format.dart';
import '../../ui/stock_pill.dart';
import 'product_providers.dart';

/// Searchable catalog: a table on wide screens, a list on phones.
class ProductsPage extends ConsumerStatefulWidget {
  const ProductsPage({super.key});

  @override
  ConsumerState<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends ConsumerState<ProductsPage> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => setState(() => _query = v.trim()));
  }

  Future<void> _create() async {
    final created = await context.push<Product>('/products/new');
    if (created != null && mounted) {
      invalidateProducts(ref);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Created ${created.name}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final canManage = ref.watch(authControllerProvider).value?.user.role.canManageCatalog ?? false;
    final products = ref.watch(productListProvider(_query));
    final all = _query.isEmpty ? products.value : ref.watch(productListProvider('')).value;

    return PageBody(
      children: [
        PageHeader(
          title: 'Products',
          subtitle: all == null ? 'Your catalog' : '${all.length} products in your catalog',
          actions: [
            if (canManage)
              FilledButton.icon(
                onPressed: _create,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New product'),
              ),
          ],
        ),
        const SizedBox(height: 24),
        if (all != null) ...[_CatalogStats(products: all), const SizedBox(height: 24)],
        TextField(
          controller: _search,
          onChanged: _onSearch,
          decoration: InputDecoration(
            hintText: 'Search by name, SKU or barcode',
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      _search.clear();
                      _onSearch('');
                    },
                  ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          clipBehavior: Clip.antiAlias,
          child: switch (products) {
            AsyncData(:final value) when value.isEmpty =>
              _query.isEmpty
                  ? EmptyState(
                      icon: Icons.inventory_2_outlined,
                      title: 'No products yet',
                      message: 'Add your first product, or scan a barcode to create one.',
                      action: canManage ? FilledButton(onPressed: _create, child: const Text('New product')) : null,
                    )
                  : EmptyState(
                      icon: Icons.search_off,
                      title: 'No matches for “$_query”',
                      message: 'Try a different name, or the exact SKU or barcode.',
                    ),
            AsyncData(:final value) => _ProductTable(products: value),
            AsyncError(:final error) => EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn’t load products',
              message: error is ApiException ? error.message : '$error',
              action: OutlinedButton(
                onPressed: () => ref.invalidate(productListProvider(_query)),
                child: const Text('Try again'),
              ),
            ),
            _ => const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator()),
            ),
          },
        ),
      ],
    );
  }
}

class _CatalogStats extends StatelessWidget {
  const _CatalogStats({required this.products});

  final List<Product> products;

  @override
  Widget build(BuildContext context) {
    final active = products.where((p) => p.active).length;
    final margins = products.map(marginOf).whereType<double>().toList();
    final avgMargin = margins.isEmpty ? null : margins.reduce((a, b) => a + b) / margins.length;
    final noBarcode = products.where((p) => p.barcodes.isEmpty).length;
    final value = products.fold<int>(0, (sum, p) => sum + p.priceCents);
    return StatGrid(
      children: [
        StatCard(
          label: 'Products',
          value: '${products.length}',
          icon: Icons.inventory_2_outlined,
          caption: '$active active',
        ),
        StatCard(
          label: 'Average margin',
          value: percent(avgMargin),
          icon: Icons.trending_up,
          caption: 'Across priced items',
        ),
        StatCard(
          label: 'Missing barcode',
          value: '$noBarcode',
          icon: Icons.qr_code_2,
          caption: noBarcode == 0 ? 'All products scannable' : 'Can’t be scanned at the till',
        ),
        StatCard(
          label: 'Average price',
          value: products.isEmpty ? '—' : formatCents(value ~/ products.length),
          icon: Icons.sell_outlined,
          caption: 'Per product',
        ),
      ],
    );
  }
}

class _ProductTable extends StatelessWidget {
  const _ProductTable({required this.products});

  final List<Product> products;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    void open(Product p) => context.push('/products/${p.id}');

    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < 720) {
          return Column(
            children: [
              for (final (i, p) in products.indexed) ...[
                if (i > 0) const Divider(),
                ListTile(
                  onTap: () => open(p),
                  shape: const RoundedRectangleBorder(),
                  leading: ProductAvatar(product: p),
                  title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    p.trackStock ? '${p.sku} · ${formatQtyIn(p.stockQty, p.unit)} in stock' : p.sku,
                    style: TextStyle(color: p.trackStock ? stockColor(context, p.stockStatus) ?? muted : muted),
                  ),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(formatCents(p.priceCents), style: theme.textTheme.titleSmall),
                      if (!p.active)
                        const StatusPill('Inactive')
                      else
                        Text(percent(marginOf(p)), style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                    ],
                  ),
                ),
              ],
            ],
          );
        }

        final head = theme.textTheme.labelMedium?.copyWith(color: muted, fontWeight: FontWeight.w600);
        Widget row(List<Widget> cells, {Color? color, VoidCallback? onTap}) => Material(
          color: color ?? Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                children: [
                  Expanded(flex: 5, child: cells[0]),
                  Expanded(flex: 3, child: cells[1]),
                  Expanded(flex: 3, child: cells[2]),
                  Expanded(
                    flex: 2,
                    child: Align(alignment: Alignment.centerRight, child: cells[3]),
                  ),
                  Expanded(
                    flex: 2,
                    child: Align(alignment: Alignment.centerRight, child: cells[4]),
                  ),
                  Expanded(
                    flex: 2,
                    child: Align(alignment: Alignment.centerRight, child: cells[5]),
                  ),
                  Expanded(
                    flex: 2,
                    child: Align(alignment: Alignment.centerRight, child: cells[6]),
                  ),
                ],
              ),
            ),
          ),
        );
        return Column(
          children: [
            row([
              Text('PRODUCT', style: head),
              Text('SKU', style: head),
              Text('BARCODE', style: head),
              Text('PRICE', style: head),
              Text('MARGIN', style: head),
              Text('IN STOCK', style: head),
              Text('STATUS', style: head),
            ], color: theme.colorScheme.surfaceContainer),
            for (final p in products) ...[
              const Divider(),
              row(onTap: () => open(p), [
                Row(
                  children: [
                    ProductAvatar(product: p, size: 32),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(p.name, style: theme.textTheme.titleSmall, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
                Text(
                  p.sku,
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                  overflow: TextOverflow.ellipsis,
                ),
                p.barcodes.isEmpty
                    ? const Align(
                        alignment: Alignment.centerLeft,
                        child: StatusPill('None', tone: PillTone.warning),
                      )
                    : Text(
                        p.barcodes.length > 1 ? '${p.barcodes.first}  +${p.barcodes.length - 1}' : p.barcodes.first,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                Text(
                  formatCents(p.priceCents),
                  style: theme.textTheme.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
                Text(percent(marginOf(p)), style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
                Text(
                  p.trackStock ? formatQtyIn(p.stockQty, p.unit) : '—',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: p.trackStock ? stockColor(context, p.stockStatus) : muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                p.active ? const StatusPill('Active', tone: PillTone.success) : const StatusPill('Inactive'),
              ]),
            ],
          ],
        );
      },
    );
  }
}
