import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ui/format.dart';
import '../products/product_providers.dart';
import '../stock/stock_dialog.dart';

/// Scan a barcode to see its product, or create one if it's unknown.
class ScanPage extends ConsumerStatefulWidget {
  const ScanPage({super.key});

  @override
  ConsumerState<ScanPage> createState() => _ScanPageState();
}

sealed class _Result {
  const _Result(this.barcode);
  final String barcode;
}

class _Loading extends _Result {
  const _Loading(super.barcode);
}

class _Found extends _Result {
  const _Found(super.barcode, this.product);
  final Product product;
}

class _Unknown extends _Result {
  const _Unknown(super.barcode);
}

class _Failed extends _Result {
  const _Failed(super.barcode, this.message);
  final String message;
}

class _ScanPageState extends ConsumerState<ScanPage> {
  _Result? _result;
  final _recent = <_Found>[];

  Future<void> _lookup(String code) async {
    setState(() => _result = _Loading(code));
    _Result next;
    try {
      final product = await ref.read(productsApiProvider).byBarcode(code);
      next = product == null ? _Unknown(code) : _Found(code, product);
    } on ApiException catch (e) {
      next = _Failed(code, e.message);
    }
    // Ignore stale responses if another scan happened meanwhile.
    if (mounted && _result?.barcode == code) setState(() => _show(next));
  }

  void _show(_Result next) {
    _result = next;
    if (next is _Found) {
      _recent
        ..removeWhere((r) => r.product.id == next.product.id)
        ..insert(0, next);
      if (_recent.length > 6) _recent.removeLast();
    }
  }

  Future<void> _create(String barcode) async {
    final created = await context.push<Product>('/products/new?barcode=${Uri.encodeQueryComponent(barcode)}');
    if (created != null && mounted) {
      invalidateProducts(ref);
      setState(() => _show(_Found(barcode, created)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final user = ref.watch(authControllerProvider).value?.user;
    final canCreate = user?.role.canManageCatalog ?? false;
    final employee = user?.isEmployee ?? false;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final gutter = wide ? 32.0 : 16.0;
    final previous = _recent.where((r) => r != _result).toList();

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 720 + 2 * gutter),
        child: BarcodeInput(
          onBarcode: _lookup,
          scanning: ref.watch(canScanProvider),
          onScanLocked: () => showScanLocked(context, ref),
          padding: EdgeInsets.fromLTRB(gutter, gutter, gutter, 0),
          hintText: 'Scan, or type a barcode and press Enter',
          child: PageBody(
            maxWidth: 720,
            children: [
              switch (_result) {
                null => _Ready(onSample: _lookup),
                _Loading(:final barcode) => _Panel(
                  child: Row(
                    children: [
                      const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 14),
                      Text('Looking up $barcode…'),
                    ],
                  ),
                ),
                _Found(:final product, :final barcode) => _FoundCard(
                  product: product,
                  barcode: barcode,
                  canEnterStock: user?.canEnterStock ?? false,
                  employee: employee,
                  onChanged: () => _lookup(barcode),
                ),
                _Unknown(:final barcode) => _Panel(
                  tone: PillTone.warning,
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('New barcode', style: theme.textTheme.titleMedium),
                          const SizedBox(height: 2),
                          Text(
                            canCreate
                                ? '$barcode isn’t in your catalog yet.'
                                : '$barcode isn’t in the catalog yet. Ask a manager to add it.',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ],
                      ),
                      if (canCreate)
                        FilledButton.icon(
                          onPressed: () => _create(barcode),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Create product'),
                        ),
                    ],
                  ),
                ),
                _Failed(:final message) => _Panel(
                  tone: PillTone.danger,
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, color: theme.colorScheme.error),
                      const SizedBox(width: 12),
                      Expanded(child: Text(message)),
                    ],
                  ),
                ),
              },
              if (previous.isNotEmpty) ...[
                const SizedBox(height: 28),
                const SectionLabel('Recent scans'),
                const SizedBox(height: 10),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final (i, r) in previous.indexed) ...[
                        if (i > 0) const Divider(),
                        ListTile(
                          shape: const RoundedRectangleBorder(),
                          onTap: () => setState(() => _result = r),
                          leading: ProductAvatar(product: r.product, size: 36),
                          title: Text(r.product.name),
                          subtitle: Text(
                            r.barcode,
                            style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
                          ),
                          trailing: Text(formatCents(r.product.priceCents), style: theme.textTheme.titleSmall),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Ready extends StatelessWidget {
  const _Ready({required this.onSample});

  final ValueChanged<String> onSample;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
              child: Icon(Icons.qr_code_scanner, size: 36, color: scheme.onPrimaryContainer),
            ),
            const SizedBox(height: 18),
            Text('Ready to scan', style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              cameraScanSupported
                  ? 'Point a USB or Bluetooth scanner at a barcode, tap the camera icon, or type the code.'
                  : 'Point a USB or Bluetooth scanner at a barcode, or type the code above.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (ApiConfig.demoMode) ...[
              const SizedBox(height: 24),
              const SectionLabel('Try a demo barcode'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final code in [...DemoBackend.sampleBarcodes.take(4), '0000000000000'])
                    ActionChip(
                      label: Text(code, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                      onPressed: () => onSample(code),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Card tinted for a status, used for loading, unknown and error results.
class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.tone = PillTone.neutral});

  final Widget child;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (Color? bg, Color? border) = switch (tone) {
      PillTone.warning =>
        dark ? (const Color(0xFF2A1A08), const Color(0xFF7A2E0E)) : (const Color(0xFFFFFAEB), const Color(0xFFFEDF89)),
      PillTone.danger => (scheme.errorContainer.withValues(alpha: 0.4), scheme.error.withValues(alpha: 0.4)),
      _ => (null, null),
    };
    return Card(
      color: bg,
      shape: border == null
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radius),
              side: BorderSide(color: border),
            ),
      child: Padding(padding: const EdgeInsets.all(20), child: child),
    );
  }
}

class _FoundCard extends StatelessWidget {
  const _FoundCard({
    required this.product,
    required this.barcode,
    required this.canEnterStock,
    required this.employee,
    required this.onChanged,
  });

  final Product product;
  final String barcode;
  final bool canEnterStock;

  /// Employees see the price and stock, not costs, and can't open products.
  final bool employee;

  /// Called after stock was updated, to show the new quantity.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    Widget fact(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
        const SizedBox(height: 2),
        Text(value, style: theme.textTheme.titleMedium),
      ],
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ProductAvatar(product: product, size: 52),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(product.name, style: theme.textTheme.titleLarge),
                      const SizedBox(height: 2),
                      Text('SKU ${product.sku}', style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
                    ],
                  ),
                ),
                product.active ? const StatusPill('Active', tone: PillTone.success) : const StatusPill('Inactive'),
              ],
            ),
            const SizedBox(height: 20),
            const Divider(),
            const SizedBox(height: 16),
            Wrap(
              spacing: 40,
              runSpacing: 16,
              children: [
                fact('Price', formatCents(product.priceCents)),
                if (!employee) ...[
                  fact('Cost', formatCents(product.costCents)),
                  fact('Margin', percent(marginOf(product))),
                  fact('Tax', taxLabel(product.taxRateBp)),
                ],
                if (product.trackStock) fact('On hand', formatQty(product.stockQty)),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Icon(Icons.qr_code_2, size: 18, color: muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    barcode,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                if (product.trackStock && canEnterStock) ...[
                  OutlinedButton(
                    onPressed: () => showStockDialog(
                      context,
                      productId: product.id,
                      productName: product.name,
                      onHand: product.stockQty,
                      initial: employee ? StockAction.count : StockAction.remove,
                    ).then((changed) => changed ? onChanged() : null),
                    child: Text(employee ? 'Count stock' : 'Update stock'),
                  ),
                  const SizedBox(width: 8),
                ],
                if (!employee)
                  OutlinedButton(
                    onPressed: () => context.push('/products/${product.id}'),
                    child: const Text('Open product'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
