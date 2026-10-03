import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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
    if (mounted && _result?.barcode == code) setState(() => _result = next);
  }

  Future<void> _create(String barcode) async {
    final created = await context.push<Product>('/products/new?barcode=${Uri.encodeQueryComponent(barcode)}');
    if (created != null && mounted) setState(() => _result = _Found(barcode, created));
  }

  @override
  Widget build(BuildContext context) {
    final canCreate = ref.watch(authControllerProvider).value?.user.role.canManageCatalog ?? false;
    return BarcodeInput(
      onBarcode: _lookup,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: switch (_result) {
              null => const _Hint(),
              _Loading() => const Padding(padding: EdgeInsets.all(24), child: LinearProgressIndicator()),
              _Found(:final product) => _ProductCard(product: product),
              _Unknown(:final barcode) => Card(
                  child: ListTile(
                    leading: const Icon(Icons.help_outline),
                    title: Text('Unknown barcode $barcode'),
                    subtitle: const Text('No product has this barcode yet.'),
                    trailing: canCreate
                        ? FilledButton(onPressed: () => _create(barcode), child: const Text('Create product'))
                        : null,
                  ),
                ),
              _Failed(:final message) => Card(
                  child: ListTile(
                    leading: Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
                    title: Text(message),
                  ),
                ),
            },
          ),
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(24),
      child: Text(
        'Scan with a hardware scanner or the camera, or type a barcode and press Enter.',
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(product.name, style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('SKU ${product.sku}', style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            Text(formatCents(product.priceCents), style: theme.textTheme.headlineSmall),
            Text('Cost ${formatCents(product.costCents)} · Tax ${product.taxRateBp / 100}%'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final b in product.barcodes) Chip(label: Text(b))],
            ),
          ],
        ),
      ),
    );
  }
}
