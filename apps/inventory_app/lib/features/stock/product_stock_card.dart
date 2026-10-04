import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/stock_pill.dart';
import 'stock_dialog.dart';
import 'stock_providers.dart';

/// Stock section of the product page: on hand, quick actions and the most
/// recent movements.
class ProductStockCard extends ConsumerWidget {
  const ProductStockCard({super.key, required this.product, required this.canManage});

  final Product product;
  final bool canManage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final history = ref.watch(productMovementsProvider(product.id));
    void update(StockAction action) => showStockDialog(
      context,
      productId: product.id,
      productName: product.name,
      onHand: product.stockQty,
      initial: action,
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: Wrap(
              spacing: 16,
              runSpacing: 16,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Stock', style: theme.textTheme.titleMedium),
                        const SizedBox(width: 8),
                        StockPill(product.stockStatus),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      product.reorderLevel > 0
                          ? 'Reorder at ${formatQty(product.reorderLevel)}'
                          : 'No reorder level set',
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ),
                if (canManage)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () => update(StockAction.receive),
                        icon: const Icon(Icons.add_box_outlined, size: 18),
                        label: const Text('Receive'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => update(StockAction.count),
                        icon: const Icon(Icons.fact_check_outlined, size: 18),
                        label: const Text('Count'),
                      ),
                      OutlinedButton.icon(
                        onPressed: product.stockQty > 0 ? () => update(StockAction.remove) : null,
                        icon: const Icon(Icons.report_outlined, size: 18),
                        label: const Text('Damage / loss'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const Divider(),
          Padding(padding: const EdgeInsets.fromLTRB(20, 14, 20, 6), child: const SectionLabel('Recent movements')),
          switch (history) {
            AsyncData(:final value) when value.isEmpty => Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Text('No stock has been recorded yet.', style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
            ),
            AsyncData(:final value) => Column(
              children: [
                for (final (i, m) in value.indexed) ...[
                  if (i > 0) const Divider(indent: 20, endIndent: 20),
                  MovementRow(movement: m),
                ],
                const SizedBox(height: 8),
              ],
            ),
            AsyncError(:final error) => Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Text(error is ApiException ? error.message : '$error'),
            ),
            _ => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          },
        ],
      ),
    );
  }
}

/// One ledger row: what happened, who recorded it, the change and the
/// quantity after.
class MovementRow extends StatelessWidget {
  const MovementRow({super.key, required this.movement, this.showProduct = false});

  final StockMovement movement;
  final bool showProduct;

  static String _when(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final l = d.toLocal();
    return '${l.day} ${months[l.month - 1]}, ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final m = movement;
    final (IconData icon, String label) = switch (m.type) {
      MovementType.receive => (Icons.add_box_outlined, 'Received'),
      MovementType.sale => (Icons.point_of_sale_outlined, 'Sold'),
      MovementType.adjust when m.delta == 0 => (Icons.fact_check_outlined, 'Counted, no change'),
      MovementType.adjust => (Icons.tune, 'Adjusted'),
      MovementType.transferIn => (Icons.login, 'Transferred in'),
      MovementType.transferOut => (Icons.logout, 'Transferred out'),
      MovementType.returned => (Icons.undo, 'Returned'),
    };
    final up = m.delta > 0;
    final deltaColor = m.delta == 0
        ? scheme.onSurfaceVariant
        : up
        ? (theme.brightness == Brightness.dark ? const Color(0xFF75E0A7) : const Color(0xFF067647))
        : scheme.error;
    final who = [?m.userName, _when(m.createdAt)].join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(8)),
            child: Icon(icon, size: 18, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showProduct) Text(m.productName, style: theme.textTheme.titleSmall),
                Text(
                  m.note.isEmpty ? label : '$label · ${m.note}',
                  style: showProduct ? theme.textTheme.bodyMedium : theme.textTheme.titleSmall,
                ),
                Text(who, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${up ? '+' : ''}${formatQty(m.delta)}',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: deltaColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.arrow_forward, size: 12, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 2),
                  Text(
                    formatQty(m.qtyAfter),
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
