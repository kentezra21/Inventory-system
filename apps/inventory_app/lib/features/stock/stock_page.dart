import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ui/stock_pill.dart';
import '../capture/capture_mode.dart';
import 'stock_dialog.dart';
import 'stock_providers.dart';

/// On-hand stock at the store, filterable to low and out-of-stock products.
class StockPage extends ConsumerStatefulWidget {
  const StockPage({super.key, this.initialFilter = StockFilter.all});

  final StockFilter initialFilter;

  @override
  ConsumerState<StockPage> createState() => _StockPageState();
}

class _StockPageState extends ConsumerState<StockPage> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  late StockFilter _filter = widget.initialFilter;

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

  Future<void> _receive() async {
    if (!await ensureCapture(context) || !mounted) return;
    await context.push<bool>('/stock/receive');
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).value?.user;
    final canManage = user?.role.canManageCatalog ?? false;
    // Employees count stock here; product details and history are for managers.
    final employee = user?.isEmployee ?? false;
    final canEnter = user?.canEnterStock ?? false;
    final levels = ref.watch(stockLevelsProvider((_query, _filter)));
    final summary = levels.value?.summary;
    final location = ref.watch(locationsProvider).value?.firstOrNull?.name;

    return PageBody(
      children: [
        if (canEnter) ...[
          ClipRRect(borderRadius: BorderRadius.circular(10), child: const CaptureBanner()),
          const SizedBox(height: 16),
        ],
        PageHeader(
          title: 'Stock',
          subtitle: location == null ? 'What’s on hand' : 'What’s on hand at $location',
          actions: [
            if (!employee)
              OutlinedButton.icon(
                onPressed: () => context.go('/stock/activity'),
                icon: const Icon(Icons.history, size: 18),
                label: const Text('Activity'),
              ),
            if (canManage)
              FilledButton.icon(
                onPressed: _receive,
                icon: const Icon(Icons.local_shipping_outlined, size: 18),
                label: const Text('Receive stock'),
              ),
          ],
        ),
        const SizedBox(height: 24),
        if (summary != null) ...[
          StatGrid(
            children: [
              StatCard(
                label: 'Tracked products',
                value: '${summary.tracked}',
                icon: Icons.inventory_2_outlined,
                caption: 'Active, counted products',
              ),
              StatCard(
                label: 'Low stock',
                value: '${summary.low}',
                icon: Icons.trending_down,
                caption: 'At or below reorder level',
              ),
              StatCard(
                label: 'Out of stock',
                value: '${summary.out}',
                icon: Icons.remove_shopping_cart_outlined,
                caption: summary.out == 0 ? 'Nothing has run out' : 'Can’t be sold until restocked',
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<StockFilter>(
              showSelectedIcon: false,
              segments: [
                const ButtonSegment(value: StockFilter.all, label: Text('All')),
                ButtonSegment(value: StockFilter.low, label: Text(summary == null ? 'Low' : 'Low (${summary.low})')),
                ButtonSegment(value: StockFilter.out, label: Text(summary == null ? 'Out' : 'Out (${summary.out})')),
              ],
              selected: {_filter},
              onSelectionChanged: (s) => setState(() => _filter = s.first),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: TextField(
                controller: _search,
                onChanged: _onSearch,
                decoration: const InputDecoration(
                  hintText: 'Search by name, SKU or barcode',
                  prefixIcon: Icon(Icons.search, size: 20),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Card(
          clipBehavior: Clip.antiAlias,
          child: switch (levels) {
            AsyncData(:final value) when value.items.isEmpty => EmptyState(
              icon: _filter == StockFilter.all ? Icons.inventory_2_outlined : Icons.check_circle_outline,
              title: switch (_filter) {
                _ when _query.isNotEmpty => 'No matches for “$_query”',
                StockFilter.all => 'No stock-tracked products',
                StockFilter.low => 'Nothing is running low',
                StockFilter.out => 'Nothing is out of stock',
              },
              message: _filter == StockFilter.all && _query.isEmpty
                  ? 'Turn on “Track stock” for a product to count it here.'
                  : null,
            ),
            AsyncData(:final value) => _LevelsTable(levels: value.items, canManage: canEnter, canOpen: !employee),
            AsyncError(:final error) => EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Couldn’t load stock',
              message: error is ApiException ? error.message : '$error',
              action: OutlinedButton(
                onPressed: () => ref.invalidate(stockLevelsProvider((_query, _filter))),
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

class _LevelsTable extends StatelessWidget {
  const _LevelsTable({required this.levels, required this.canManage, required this.canOpen});

  final List<StockLevel> levels;

  /// Whether stock can be updated from the list.
  final bool canManage;

  /// Whether a row opens the product (managers); for employees it counts.
  final bool canOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    const tabular = [FontFeature.tabularFigures()];
    void adjust(StockLevel l) => showStockDialog(
      context,
      productId: l.productId,
      productName: l.name,
      onHand: l.qty,
      initial: StockAction.count,
    );
    void open(StockLevel l) => canOpen ? context.push('/products/${l.productId}') : (canManage ? adjust(l) : null);
    Widget qtyText(StockLevel l, TextStyle? style) => Text(
      formatQty(l.qty),
      style: style?.copyWith(color: stockColor(context, l.status), fontFeatures: tabular),
    );

    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < 720) {
          return Column(
            children: [
              for (final (i, l) in levels.indexed) ...[
                if (i > 0) const Divider(),
                ListTile(
                  onTap: () => open(l),
                  shape: const RoundedRectangleBorder(),
                  title: Text(l.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    l.reorderLevel > 0 ? '${l.sku} · reorder at ${formatQty(l.reorderLevel)}' : l.sku,
                    style: TextStyle(color: muted),
                  ),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [qtyText(l, theme.textTheme.titleMedium), StockPill(l.status)],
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
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
              child: Row(
                children: [
                  Expanded(flex: 5, child: cells[0]),
                  Expanded(flex: 3, child: cells[1]),
                  Expanded(
                    flex: 2,
                    child: Align(alignment: Alignment.centerRight, child: cells[2]),
                  ),
                  Expanded(
                    flex: 2,
                    child: Align(alignment: Alignment.centerRight, child: cells[3]),
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    flex: 2,
                    child: Align(alignment: Alignment.centerLeft, child: cells[4]),
                  ),
                  SizedBox(width: 48, child: cells[5]),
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
              Text('ON HAND', style: head),
              Text('REORDER AT', style: head),
              Text('STATUS', style: head),
              const SizedBox(),
            ], color: theme.colorScheme.surfaceContainer),
            for (final l in levels) ...[
              const Divider(),
              row(onTap: () => open(l), [
                Text(l.name, style: theme.textTheme.titleSmall, overflow: TextOverflow.ellipsis),
                Text(
                  l.sku,
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                  overflow: TextOverflow.ellipsis,
                ),
                qtyText(l, theme.textTheme.titleSmall),
                Text(
                  l.reorderLevel > 0 ? formatQty(l.reorderLevel) : '—',
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted, fontFeatures: tabular),
                ),
                StockPill(l.status),
                canManage
                    ? IconButton(
                        tooltip: 'Update stock',
                        icon: const Icon(Icons.edit_note, size: 20),
                        onPressed: () => adjust(l),
                      )
                    : const SizedBox(),
              ]),
            ],
          ],
        );
      },
    );
  }
}
