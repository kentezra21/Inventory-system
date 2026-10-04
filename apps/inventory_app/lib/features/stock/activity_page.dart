import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'product_stock_card.dart';

/// The most recent stock movements across all products.
final recentActivityProvider = FutureProvider.autoDispose<List<StockMovement>>(
  (ref) => ref.watch(inventoryApiProvider).movements(limit: 200),
);

enum _Kind { all, received, sold, damage, counts }

/// Everything recorded against stock: deliveries, sales, damage and counts,
/// with who recorded it and when.
class ActivityPage extends ConsumerStatefulWidget {
  const ActivityPage({super.key});

  @override
  ConsumerState<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends ConsumerState<ActivityPage> {
  var _kind = _Kind.all;

  bool _matches(StockMovement m) => switch (_kind) {
    _Kind.all => true,
    _Kind.received => m.type == MovementType.receive,
    _Kind.sold => m.type == MovementType.sale,
    _Kind.damage => m.type == MovementType.adjust && m.delta < 0 && !m.note.startsWith('Stock count'),
    _Kind.counts => m.type == MovementType.adjust && (m.delta >= 0 || m.note.startsWith('Stock count')),
  };

  @override
  Widget build(BuildContext context) {
    final activity = ref.watch(recentActivityProvider);
    return RefreshIndicator(
      onRefresh: () => ref.refresh(recentActivityProvider.future),
      child: PageBody(
        maxWidth: 960,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => context.go('/stock'),
              icon: const Icon(Icons.arrow_back, size: 18),
              label: const Text('Stock'),
            ),
          ),
          const SizedBox(height: 8),
          const PageHeader(title: 'Activity', subtitle: 'Everything recorded against stock, newest first'),
          const SizedBox(height: 20),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (k, label) in [
                  (_Kind.all, 'All'),
                  (_Kind.received, 'Received'),
                  (_Kind.sold, 'Sold'),
                  (_Kind.damage, 'Damage & loss'),
                  (_Kind.counts, 'Counts'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: _kind == k,
                      onSelected: (_) => setState(() => _kind = k),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            clipBehavior: Clip.antiAlias,
            child: switch (activity) {
              AsyncData(:final value) => () {
                final rows = value.where(_matches).toList();
                if (rows.isEmpty) {
                  return const EmptyState(icon: Icons.history, title: 'Nothing recorded yet');
                }
                return Column(
                  children: [
                    for (final (i, m) in rows.indexed) ...[
                      if (i > 0) const Divider(indent: 20, endIndent: 20),
                      InkWell(
                        onTap: () => context.push('/products/${m.productId}'),
                        child: MovementRow(movement: m, showProduct: true),
                      ),
                    ],
                  ],
                );
              }(),
              AsyncError(:final error) => EmptyState(
                icon: Icons.cloud_off_outlined,
                title: 'Couldn’t load activity',
                message: error is ApiException ? error.message : '$error',
                action: OutlinedButton(
                  onPressed: () => ref.invalidate(recentActivityProvider),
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
      ),
    );
  }
}
