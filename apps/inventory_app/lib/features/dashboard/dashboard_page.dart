import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ui/format.dart';
import '../products/product_providers.dart';

/// Owner/manager home. Shows catalog health today; live sales tiles arrive
/// with the `/reports/*` and `/events/stream` endpoints (phase 7 in
/// docs/architecture.md).
class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final user = ref.watch(authControllerProvider).value?.user;
    final products = ref.watch(productListProvider(''));
    final hour = DateTime.now().hour;
    final greeting = hour < 12 ? 'Good morning' : (hour < 17 ? 'Good afternoon' : 'Good evening');
    final firstName = (user?.name ?? '').split(RegExp(r'[ (]')).first;

    return PageBody(
      children: [
        PageHeader(
          title: firstName.isEmpty ? greeting : '$greeting, $firstName',
          subtitle: 'Here’s how your catalog looks today.',
          actions: [
            OutlinedButton.icon(
              onPressed: () => context.go('/scan'),
              icon: const Icon(Icons.qr_code_scanner, size: 18),
              label: const Text('Scan'),
            ),
            FilledButton.icon(
              onPressed: () => context.push('/products/new').then((p) {
                if (p != null) invalidateProducts(ref);
              }),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('New product'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        switch (products) {
          AsyncData(:final value) => _Overview(products: value),
          AsyncError(:final error) => Card(
            child: EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn’t load your catalog',
              message: error is ApiException ? error.message : '$error',
              action: OutlinedButton(
                onPressed: () => ref.invalidate(productListProvider('')),
                child: const Text('Try again'),
              ),
            ),
          ),
          _ => const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: CircularProgressIndicator()),
          ),
        },
        const SizedBox(height: 16),
        _SalesPlaceholder(theme: theme),
      ],
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({required this.products});

  final List<Product> products;

  @override
  Widget build(BuildContext context) {
    final active = products.where((p) => p.active).toList();
    final priced = active.where((p) => marginOf(p) != null).toList()
      ..sort((a, b) => marginOf(a)!.compareTo(marginOf(b)!));
    final avgMargin = priced.isEmpty ? null : priced.map((p) => marginOf(p)!).reduce((a, b) => a + b) / priced.length;
    final noBarcode = active.where((p) => p.barcodes.isEmpty).toList();
    final tracked = active.where((p) => p.trackStock).toList();
    final out = tracked.where((p) => p.stockStatus == StockStatus.out).toList();
    final low = tracked.where((p) => p.stockStatus == StockStatus.low).toList();

    final attention = [
      for (final p in out) (p, 'Out of stock', PillTone.danger),
      for (final p in low) (p, '${formatQty(p.stockQty)} left', PillTone.warning),
      for (final p in noBarcode) (p, 'No barcode', PillTone.warning),
      for (final p in priced.where((p) => marginOf(p)! < 0.1)) (p, 'Margin ${percent(marginOf(p))}', PillTone.danger),
    ];

    return LayoutBuilder(
      builder: (context, c) {
        final lists = [
          _ListCard(
            title: 'Needs attention',
            subtitle: 'Low stock, missing barcodes or margins under 10%',
            empty: 'Everything looks healthy.',
            fill: c.maxWidth >= 840,
            rows: [for (final (p, label, tone) in attention.take(6)) (p, StatusPill(label, tone: tone))],
          ),
          _ListCard(
            title: 'Best margins',
            subtitle: 'Active products earning the most per sale',
            empty: 'Add prices to see margins.',
            fill: c.maxWidth >= 840,
            rows: [
              for (final p in priced.reversed.take(6))
                (p, Text(percent(marginOf(p)), style: Theme.of(context).textTheme.titleSmall)),
            ],
          ),
        ];
        return Column(
          children: [
            StatGrid(
              children: [
                StatCard(
                  label: 'Active products',
                  value: '${active.length}',
                  icon: Icons.inventory_2_outlined,
                  caption: '${products.length - active.length} inactive',
                ),
                StatCard(
                  label: 'Average margin',
                  value: percent(avgMargin),
                  icon: Icons.trending_up,
                  caption: 'Active, priced items',
                ),
                StatCard(
                  label: 'Missing barcode',
                  value: '${noBarcode.length}',
                  icon: Icons.qr_code_2,
                  caption: noBarcode.isEmpty ? 'All products scannable' : 'Can’t be scanned at the till',
                ),
                StatCard(
                  label: 'Low stock',
                  value: '${low.length + out.length}',
                  icon: Icons.trending_down,
                  caption: out.isEmpty ? 'Nothing has run out' : '${out.length} out of stock',
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (c.maxWidth >= 840)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: lists[0]),
                    const SizedBox(width: 16),
                    Expanded(child: lists[1]),
                  ],
                ),
              )
            else ...[
              lists[0],
              const SizedBox(height: 16),
              lists[1],
            ],
          ],
        );
      },
    );
  }
}

class _ListCard extends StatelessWidget {
  const _ListCard({
    required this.title,
    required this.subtitle,
    required this.empty,
    required this.rows,
    required this.fill,
  });

  final String title;
  final String subtitle;
  final String empty;
  final List<(Product, Widget)> rows;

  /// True when the card has a fixed height (side by side), so an empty
  /// list can center its message in the spare space.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final allClear = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: theme.colorScheme.primaryContainer, shape: BoxShape.circle),
          child: Icon(Icons.check_rounded, color: theme.colorScheme.onPrimaryContainer),
        ),
        const SizedBox(height: 12),
        Text(empty, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
      ],
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
              ],
            ),
          ),
          if (rows.isEmpty)
            fill
                ? Expanded(child: Center(child: allClear))
                : Padding(padding: const EdgeInsets.only(bottom: 24), child: allClear),
          for (final (p, trailing) in rows) ...[
            const Divider(),
            ListTile(
              shape: const RoundedRectangleBorder(),
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              onTap: () => context.push('/products/${p.id}'),
              leading: ProductAvatar(product: p, size: 34),
              title: Text(p.name, style: theme.textTheme.titleSmall, overflow: TextOverflow.ellipsis),
              subtitle: Text(p.sku, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
              trailing: trailing,
            ),
          ],
        ],
      ),
    );
  }
}

class _SalesPlaceholder extends StatelessWidget {
  const _SalesPlaceholder({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(10)),
              child: Icon(Icons.show_chart, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Live sales', style: theme.textTheme.titleMedium),
                      const StatusPill('Coming soon'),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Revenue, top sellers and low-stock alerts will stream in here once the POS starts selling.',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
