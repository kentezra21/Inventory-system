import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../products/product_providers.dart';
import 'quick_add_dialog.dart';

/// Picks a stock-tracked product by name, SKU or barcode, or (for those who
/// manage products) adds a new one. Returns null if the dialog is dismissed.
Future<Product?> showProductSearchDialog(BuildContext context) =>
    showDialog<Product>(context: context, builder: (_) => const _ProductSearchDialog());

class _ProductSearchDialog extends ConsumerStatefulWidget {
  const _ProductSearchDialog();

  @override
  ConsumerState<_ProductSearchDialog> createState() => _ProductSearchDialogState();
}

class _ProductSearchDialogState extends ConsumerState<_ProductSearchDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final results = ref.watch(productListProvider(_query));
    final canCreate = ref.watch(authControllerProvider).value?.user.role.canManageCatalog ?? false;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Add a product', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 16),
                  TextField(
                    autofocus: true,
                    onChanged: (v) => setState(() => _query = v.trim()),
                    decoration: const InputDecoration(
                      hintText: 'Search by name, SKU or barcode',
                      prefixIcon: Icon(Icons.search, size: 20),
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: switch (results) {
                AsyncData(:final value) => () {
                  final tracked = value.where((p) => p.trackStock).toList();
                  if (tracked.isEmpty) {
                    return const EmptyState(icon: Icons.search_off, title: 'No stock-tracked products found');
                  }
                  return ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 12),
                    itemCount: tracked.length,
                    itemBuilder: (context, i) {
                      final p = tracked[i];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                        shape: const RoundedRectangleBorder(),
                        leading: ProductAvatar(product: p, size: 36),
                        title: Text(p.name),
                        subtitle: Text('${p.sku} · ${formatQtyIn(p.stockQty, p.unit)} on hand'),
                        onTap: () => Navigator.of(context).pop(p),
                      );
                    },
                  );
                }(),
                AsyncError(:final error) => EmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Couldn’t load products',
                  message: error is ApiException ? error.message : '$error',
                ),
                _ => const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              },
            ),
            if (canCreate) ...[
              const Divider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () async {
                      final navigator = Navigator.of(context);
                      final digits = RegExp(r'^[0-9]{4,}$').hasMatch(_query);
                      final added = await showQuickAddDialog(
                        context,
                        barcode: digits ? _query : '',
                        name: digits ? '' : _query,
                        withCount: false,
                      );
                      if (added != null) navigator.pop(added.product);
                    },
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(_query.isEmpty ? 'Add a new product' : 'Not listed? Add “$_query”'),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
