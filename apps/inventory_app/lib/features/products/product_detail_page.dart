import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ui/format.dart';
import '../stock/product_stock_card.dart';
import 'barcode_tools.dart';
import 'product_providers.dart';

class ProductDetailPage extends ConsumerWidget {
  const ProductDetailPage({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final product = ref.watch(productProvider(id));
    final canManage = ref.watch(authControllerProvider).value?.user.role.canManageCatalog ?? false;
    void back() => context.canPop() ? context.pop() : context.go('/products');

    return switch (product) {
      AsyncData(:final value) => _Body(product: value, canManage: canManage, onBack: back),
      AsyncError(:final error) => EmptyState(
        icon: Icons.inventory_2_outlined,
        title: error is ApiException && error.isNotFound ? 'Product not found' : 'Couldn’t load product',
        message: error is ApiException ? error.message : '$error',
        action: OutlinedButton(onPressed: back, child: const Text('Back to products')),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.product, required this.canManage, required this.onBack});

  final Product product;
  final bool canManage;
  final VoidCallback onBack;

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final updated = await context.push<Product>('/products/${product.id}/edit', extra: product);
    if (updated != null) invalidateProducts(ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final margin = marginOf(product);

    return PageBody(
      maxWidth: 960,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back, size: 18),
            label: const Text('Products'),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProductAvatar(product: product, size: 56),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(product.name, style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('SKU ${product.sku}', style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
                      product.active
                          ? const StatusPill('Active', tone: PillTone.success)
                          : const StatusPill('Inactive'),
                    ],
                  ),
                ],
              ),
            ),
            if (canManage) ...[
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: () => _edit(context, ref),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Edit'),
              ),
            ],
          ],
        ),
        const SizedBox(height: 24),
        StatGrid(
          children: [
            StatCard(
              label: 'Price',
              value: formatCents(product.priceCents),
              icon: Icons.sell_outlined,
              caption: 'Tax ${taxLabel(product.taxRateBp)}',
            ),
            StatCard(
              label: 'Cost',
              value: formatCents(product.costCents),
              icon: Icons.receipt_long_outlined,
              caption: 'Per unit',
            ),
            StatCard(
              label: 'Margin',
              value: percent(margin),
              icon: Icons.trending_up,
              caption: '${formatCents(product.priceCents - product.costCents)} per unit',
            ),
            StatCard(
              label: 'On hand',
              value: product.trackStock ? formatQtyIn(product.stockQty, product.unit) : '—',
              icon: Icons.inventory_outlined,
              caption: !product.trackStock
                  ? 'Stock isn’t tracked'
                  : switch (product.stockStatus) {
                      StockStatus.out => 'Out of stock',
                      StockStatus.low => 'Running low',
                      StockStatus.inStock => 'In stock',
                    },
            ),
          ],
        ),
        if (product.trackStock) ...[
          const SizedBox(height: 16),
          ProductStockCard(product: product, canManage: canManage),
        ],
        const SizedBox(height: 16),
        _BarcodesCard(product: product, canManage: canManage),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Details', style: theme.textTheme.titleMedium),
                const SizedBox(height: 16),
                _Field('Description', product.description.isEmpty ? 'No description' : product.description),
                _Field('Tax rate', taxLabel(product.taxRateBp)),
                _Field('Created', _date(product.createdAt)),
                _Field('Last updated', _date(product.updatedAt)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static String _date(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final l = d.toLocal();
    return '${l.day} ${months[l.month - 1]} ${l.year}, ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }
}

class _Field extends StatelessWidget {
  const _Field(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

class _BarcodesCard extends ConsumerStatefulWidget {
  const _BarcodesCard({required this.product, required this.canManage});

  final Product product;
  final bool canManage;

  @override
  ConsumerState<_BarcodesCard> createState() => _BarcodesCardState();
}

class _BarcodesCardState extends ConsumerState<_BarcodesCard> {
  final _input = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _run(Future<Product> Function(ProductsApi api) action, String done) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action(ref.read(productsApiProvider));
      invalidateProducts(ref);
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final code = normalizeBarcode(_input.text);
    if (code == null) return;
    _input.clear();
    await _run((api) => api.addBarcode(widget.product.id, code), 'Added barcode $code');
  }

  Future<void> _generate() async {
    if (!await checkBarcodeLabels(context, ref)) return;
    final String code;
    try {
      setState(() => _busy = true);
      code = await newStoreBarcode(ref);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    await _run(
      (api) => api.addBarcode(widget.product.id, code),
      'Made barcode $code: print labels to stick on the items',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final codes = widget.product.barcodes;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Barcodes', style: theme.textTheme.titleMedium),
                const SizedBox(width: 8),
                StatusPill('${codes.length}'),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Any of these codes finds this product at the till.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            if (codes.isEmpty)
              const StatusPill('No barcode yet: this product can’t be scanned', tone: PillTone.warning)
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in codes)
                    InputChip(
                      avatar: const Icon(Icons.qr_code_2, size: 16),
                      label: Text(c, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: c));
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Copied $c')));
                      },
                      onDeleted: widget.canManage && !_busy
                          ? () => _run((api) => api.removeBarcode(widget.product.id, c), 'Removed barcode $c')
                          : null,
                      deleteButtonTooltipMessage: 'Remove barcode',
                    ),
                ],
              ),
            if (widget.canManage) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      enabled: !_busy,
                      onSubmitted: (_) => _add(),
                      decoration: const InputDecoration(
                        hintText: 'Add a barcode',
                        prefixIcon: Icon(Icons.add, size: 20),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(onPressed: _busy ? null : _add, child: const Text('Add')),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.canManage)
                  Tooltip(
                    message: 'Make a new barcode for items that don’t have one',
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _generate,
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: const Row(mainAxisSize: MainAxisSize.min, children: [Text('Generate barcode'), ProTag()]),
                    ),
                  ),
                if (codes.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () => printProductLabels(context, ref, widget.product),
                    icon: const Icon(Icons.print_outlined, size: 18),
                    label: const Row(mainAxisSize: MainAxisSize.min, children: [Text('Print labels'), ProTag()]),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
