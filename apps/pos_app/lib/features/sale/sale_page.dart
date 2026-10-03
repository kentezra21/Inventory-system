import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cart.dart';

/// Scan items into the cart. Checkout and offline mode come in later phases.
class SalePage extends ConsumerStatefulWidget {
  const SalePage({super.key});

  @override
  ConsumerState<SalePage> createState() => _SalePageState();
}

class _SalePageState extends ConsumerState<SalePage> {
  int _pending = 0;

  Future<void> _onBarcode(String code) async {
    setState(() => _pending++);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final product = await ref.read(productsApiProvider).byBarcode(code);
      if (product == null) {
        messenger.showSnackBar(SnackBar(content: Text('Unknown barcode $code')));
      } else if (!product.active) {
        messenger.showSnackBar(SnackBar(content: Text('${product.name} is not for sale')));
      } else {
        ref.read(cartProvider.notifier).add(product);
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _pending--);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authControllerProvider).value;
    final lines = ref.watch(cartProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sale'),
        actions: [
          if (session != null) Center(child: Text(session.user.name)),
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(authControllerProvider.notifier).logout(),
          ),
        ],
        bottom: _pending > 0
            ? const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator())
            : null,
      ),
      body: BarcodeInput(
        onBarcode: _onBarcode,
        child: lines.isEmpty
            ? const Center(child: Text('Scan an item to start a sale'))
            : ListView.separated(
                itemCount: lines.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) => _CartLineTile(line: lines[i]),
              ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Total ${formatCents(cartTotalCents(lines))}', style: theme.textTheme.titleLarge),
                    Text('incl. tax ${formatCents(cartTaxCents(lines))}', style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              TextButton(
                onPressed: lines.isEmpty ? null : () => ref.read(cartProvider.notifier).clear(),
                child: const Text('Clear'),
              ),
              const SizedBox(width: 8),
              const FilledButton(onPressed: null, child: Text('Checkout')), // phase 5
            ],
          ),
        ),
      ),
    );
  }
}

class _CartLineTile extends ConsumerWidget {
  const _CartLineTile({required this.line});

  final CartLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.read(cartProvider.notifier);
    final id = line.product.id;
    return ListTile(
      title: Text(line.product.name),
      subtitle: Text('${formatCents(line.product.priceCents)} each'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Remove one',
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: () => cart.setQty(id, line.qty - 1),
          ),
          Text('${line.qty}'),
          IconButton(
            tooltip: 'Add one',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => cart.setQty(id, line.qty + 1),
          ),
          SizedBox(
            width: 96,
            child: Text(formatCents(line.lineTotalCents), textAlign: TextAlign.end),
          ),
        ],
      ),
    );
  }
}
