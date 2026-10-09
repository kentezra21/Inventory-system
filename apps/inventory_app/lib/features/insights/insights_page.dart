import 'dart:async';
import 'dart:math' as math;

import 'package:core/core.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../dashboard/analytics.dart' show chartColor, compactCents;
import 'pro_ops_tabs.dart';

/// Pro reports for managers: weekly and monthly reports, credit sales,
/// worker hours, staff, customers, products, expiring stock and the receipt
/// archive.
class InsightsPage extends StatelessWidget {
  const InsightsPage({super.key});

  static const _tabs = [
    (Icons.summarize_outlined, 'Reports'),
    (Icons.account_balance_wallet_outlined, 'Credit'),
    (Icons.timer_outlined, 'Hours'),
    (Icons.badge_outlined, 'Staff'),
    (Icons.people_outline, 'Customers'),
    (Icons.speed_outlined, 'Products'),
    (Icons.event_busy_outlined, 'Expiring'),
    (Icons.receipt_long_outlined, 'Receipts'),
  ];

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: _tabs.length,
      child: Column(
        children: [
          Material(
            color: Theme.of(context).colorScheme.surface,
            child: TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [for (final (icon, label) in _tabs) Tab(icon: Icon(icon, size: 20), text: label, height: 56)],
            ),
          ),
          const Divider(height: 1),
          const Expanded(
            child: TabBarView(
              children: [
                ReportsTab(),
                CreditTab(),
                HoursTab(),
                _StaffTab(),
                _CustomersTab(),
                _ProductsTab(),
                _ExpiringTab(),
                _ReceiptsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// Shared pieces ------------------------------------------------------------------

/// "Last 7 / 30 / 90 days" as a range ending now.
DayRange _lastDays(int days) {
  final today = DayRange.today();
  return DayRange(today.from.subtract(Duration(days: days - 1)), today.to);
}

class _Periods extends StatelessWidget {
  const _Periods({required this.days, required this.onChanged});

  final int days;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      for (final d in const [7, 30, 90])
        ChoiceChip(label: Text('$d days'), selected: days == d, showCheckmark: false, onSelected: (_) => onChanged(d)),
    ],
  );
}

/// The tab's body for plans without [feature]: a greyed sample with
/// "Pay more to unlock".
class LockedInsight extends StatelessWidget {
  const LockedInsight({super.key, required this.feature, required this.title, required this.about});

  final String feature;
  final String title;
  final String about;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PageBody(
      maxWidth: 900,
      children: [
        Text(title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(about, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 16),
        ProLock(
          feature: feature,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  SizedBox(
                    height: 140,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (final h in const [0.5, 0.8, 0.35, 0.95, 0.6, 0.7, 0.45, 0.85])
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              child: FractionallySizedBox(
                                heightFactor: h,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: chartColor(context),
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  for (var i = 0; i < 4; i++)
                    const ListTile(
                      leading: CircleAvatar(child: Icon(Icons.person_outline)),
                      title: Text('••••••••••'),
                      subtitle: Text('•••• · ••••'),
                      trailing: Text('KSh •••'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Widget _async<T>(AsyncValue<T> v, Widget Function(T) data, VoidCallback retry) => switch (v) {
  AsyncData(:final value) => data(value),
  AsyncError(:final error) => Padding(
    padding: const EdgeInsets.all(32),
    child: EmptyState(
      icon: Icons.cloud_off_outlined,
      title: 'Couldn’t load this',
      message: error is ApiException ? error.message : '$error',
      action: OutlinedButton(onPressed: retry, child: const Text('Try again')),
    ),
  ),
  _ => const Padding(
    padding: EdgeInsets.all(48),
    child: Center(child: CircularProgressIndicator()),
  ),
};

String _date(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${months[d.month - 1]}';
}

String _days(double d) => d < 1 ? 'under a day' : '${d.round()} ${d.round() == 1 ? 'day' : 'days'}';

const _tabular = [FontFeature.tabularFigures()];

// Staff --------------------------------------------------------------------------

final _staffProvider = FutureProvider.autoDispose.family<List<StaffPerformance>, int>(
  (ref, days) => ref.watch(insightsApiProvider).staff(_lastDays(days)),
);

class _StaffTab extends ConsumerStatefulWidget {
  const _StaffTab();

  @override
  ConsumerState<_StaffTab> createState() => _StaffTabState();
}

class _StaffTabState extends ConsumerState<_StaffTab> {
  var _days = 30;

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(licenseInfoProvider).has(Feature.staffPerformance)) {
      return const LockedInsight(
        feature: Feature.staffPerformance,
        title: 'Staff performance',
        about: 'Each employee’s sales, average ticket and daily trend, with drill-down.',
      );
    }
    final staff = ref.watch(_staffProvider(_days));
    final theme = Theme.of(context);
    return PageBody(
      maxWidth: 1100,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Staff performance', style: theme.textTheme.headlineSmall),
            _Periods(days: _days, onChanged: (d) => setState(() => _days = d)),
          ],
        ),
        const SizedBox(height: 16),
        _async(staff, (items) {
          if (items.isEmpty) {
            return const EmptyState(
              icon: Icons.badge_outlined,
              title: 'No sales in this period',
              message: 'Staff appear here once they ring up sales.',
            );
          }
          final best = items.first.totalCents;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Revenue by employee', style: theme.textTheme.titleMedium),
                      Text(
                        'Last $_days days · tap a name for their trend',
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 16),
                      for (final s in items)
                        InkWell(
                          onTap: () => _showStaff(context, s, _days),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 150,
                                  child: Text(
                                    s.name,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                                Expanded(
                                  child: LayoutBuilder(
                                    builder: (context, c) => Align(
                                      alignment: Alignment.centerLeft,
                                      child: TweenAnimationBuilder<double>(
                                        tween: Tween(begin: 0, end: best == 0 ? 0 : s.totalCents / best),
                                        duration: const Duration(milliseconds: 600),
                                        curve: Curves.easeOutCubic,
                                        builder: (context, f, _) => Container(
                                          width: math.max(4, c.maxWidth * f),
                                          height: 14,
                                          decoration: BoxDecoration(
                                            color: chartColor(context),
                                            borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                SizedBox(
                                  width: 110,
                                  child: Text(
                                    formatCents(s.totalCents),
                                    textAlign: TextAlign.right,
                                    style: theme.textTheme.titleSmall?.copyWith(fontFeatures: _tabular),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              for (final s in items) _StaffCard(s, onTap: () => _showStaff(context, s, _days)),
            ],
          );
        }, () => ref.invalidate(_staffProvider(_days))),
      ],
    );
  }
}

class _StaffCard extends StatelessWidget {
  const _StaffCard(this.s, {required this.onTap});

  final StaffPerformance s;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    Widget fact(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: theme.textTheme.titleSmall?.copyWith(fontFeatures: _tabular)),
        Text(label, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
      ],
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(child: Text(initials(s.name))),
                  const SizedBox(width: 12),
                  Expanded(child: Text(s.name, style: theme.textTheme.titleMedium)),
                  const Icon(Icons.chevron_right),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 28,
                runSpacing: 10,
                children: [
                  fact('revenue', formatCents(s.totalCents)),
                  fact('sales', '${s.saleCount}'),
                  fact('average sale', formatCents(s.avgTicketCents)),
                  fact('items per sale', s.itemsPerSale.toStringAsFixed(1)),
                  fact('per day worked', formatCents(s.perDayCents)),
                  fact('days worked', '${s.daysWorked}'),
                  if (s.discountCents > 0) fact('discounts given', formatCents(s.discountCents)),
                  fact('with a customer', '${s.customers}'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Drill-down: one employee's daily sales, busiest hours and best sellers.
void _showStaff(BuildContext context, StaffPerformance s, int days) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 760),
    builder: (_) => FractionallySizedBox(heightFactor: 0.85, child: _StaffDetail(s, days)),
  );
}

class _StaffDetail extends ConsumerWidget {
  const _StaffDetail(this.s, this.days);

  final StaffPerformance s;
  final int days;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant);
    final range = _lastDays(days);
    final top = ref.watch(_staffTopProvider((s.id, days)));
    final daily = s.daily;
    final maxY = math.max(1, daily.fold<int>(0, (a, d) => math.max(a, d.totalCents))) * 1.2;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text(s.name, style: theme.textTheme.headlineSmall),
        Text(
          '${formatCents(s.totalCents)} from ${s.saleCount} sales in the last $days days',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        Text('Sales per day', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        SizedBox(
          height: 180,
          child: LineChart(
            LineChartData(
              minY: 0,
              maxY: maxY,
              borderData: FlBorderData(show: false),
              gridData: FlGridData(
                drawVerticalLine: false,
                horizontalInterval: maxY / 4,
                getDrawingHorizontalLine: (_) => FlLine(color: scheme.outlineVariant, strokeWidth: 1),
              ),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 40,
                    interval: maxY / 4,
                    getTitlesWidget: (v, m) =>
                        v >= maxY * 0.99 ? const SizedBox.shrink() : Text(compactCents(v.round()), style: muted),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 22,
                    interval: 1,
                    getTitlesWidget: (v, m) {
                      final i = v.toInt();
                      final step = math.max(1, (daily.length / 6).ceil());
                      if (i < 0 || i >= daily.length || (daily.length - 1 - i) % step != 0) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(_date(daily[i].date), style: muted),
                      );
                    },
                  ),
                ),
              ),
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) => scheme.inverseSurface,
                  getTooltipItems: (spots) => [
                    for (final sp in spots)
                      LineTooltipItem(
                        '${_date(daily[sp.x.toInt()].date)}\n${formatCents(sp.y.round())}',
                        TextStyle(color: scheme.onInverseSurface, fontSize: 12),
                      ),
                  ],
                ),
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: [for (final (i, d) in daily.indexed) FlSpot(i.toDouble(), d.totalCents.toDouble())],
                  isCurved: true,
                  preventCurveOverShooting: true,
                  color: chartColor(context),
                  barWidth: 2.5,
                  dotData: const FlDotData(show: false),
                  belowBarData: BarAreaData(show: true, color: chartColor(context).withValues(alpha: 0.1)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        Text('What they sell most', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        _async(
          top,
          (items) => Column(
            children: [
              if (items.isEmpty) const ListTile(title: Text('No sales in this period.')),
              for (final t in items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t.name),
                  subtitle: Text('${formatQty(t.qty)} sold'),
                  trailing: Text(formatCents(t.revenueCents), style: const TextStyle(fontFeatures: _tabular)),
                  onTap: () {
                    Navigator.pop(context);
                    context.push('/products/${t.productId}');
                  },
                ),
            ],
          ),
          () => ref.invalidate(_staffTopProvider((s.id, days))),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () {
            Navigator.pop(context);
            _openReceipts(context, range, s.name);
          },
          icon: const Icon(Icons.receipt_long_outlined, size: 18),
          label: Text('${s.name.split(' ').first}’s receipts'),
        ),
      ],
    );
  }
}

final _staffTopProvider = FutureProvider.autoDispose.family<List<TopProduct>, (String, int)>(
  (ref, k) => ref.watch(reportsApiProvider).topProducts(_lastDays(k.$2), limit: 8, cashierId: k.$1),
);

// Customers ------------------------------------------------------------------------

final _customersProvider = FutureProvider.autoDispose.family<(List<CustomerPerformance>, CustomerSummary), int>(
  (ref, days) => ref.watch(insightsApiProvider).customers(_lastDays(days)),
);

class _CustomersTab extends ConsumerStatefulWidget {
  const _CustomersTab();

  @override
  ConsumerState<_CustomersTab> createState() => _CustomersTabState();
}

class _CustomersTabState extends ConsumerState<_CustomersTab> {
  var _days = 30;

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(licenseInfoProvider).has(Feature.staffPerformance)) {
      return const LockedInsight(
        feature: Feature.staffPerformance,
        title: 'Customer performance',
        about: 'Your best customers, how often they come back and what they spend.',
      );
    }
    final theme = Theme.of(context);
    final data = ref.watch(_customersProvider(_days));
    return PageBody(
      maxWidth: 1100,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Customers', style: theme.textTheme.headlineSmall),
            _Periods(days: _days, onChanged: (d) => setState(() => _days = d)),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Counts sales where the cashier added the customer’s phone at checkout.',
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        _async(data, (d) {
          final (items, sum) = d;
          final share = sum.allCents == 0 ? 0 : (sum.identifiedCents / sum.allCents * 100).round();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StatGrid(
                children: [
                  StatCard(label: 'Customers', value: '${sum.customers}', icon: Icons.people_outline),
                  StatCard(
                    label: 'Came back',
                    value: '${sum.returning}',
                    icon: Icons.replay_rounded,
                    caption: 'More than one visit',
                  ),
                  StatCard(
                    label: 'Their spend',
                    value: formatCents(sum.identifiedCents),
                    icon: Icons.payments_outlined,
                    caption: '$share% of all sales',
                  ),
                  StatCard(
                    label: 'Sales with a customer',
                    value: '${sum.identifiedSales}',
                    icon: Icons.receipt_long_outlined,
                    caption: 'of ${sum.allSales}',
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Card(
                child: items.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('No customers recorded yet. Cashiers can add one at checkout.'),
                      )
                    : Column(
                        children: [
                          for (final (i, c) in items.indexed) ...[
                            if (i > 0) const Divider(height: 1),
                            ListTile(
                              leading: CircleAvatar(child: Text(c.name.isEmpty ? '#' : initials(c.name))),
                              title: Text(c.name.isEmpty ? c.phone : '${c.name} · ${c.phone}'),
                              subtitle: Text(
                                '${c.visits} ${c.visits == 1 ? 'visit' : 'visits'} · avg ${formatCents(c.avgTicketCents)}'
                                ' · last ${_date(c.lastVisit)}${c.returning ? ' · regular' : ''}',
                              ),
                              trailing: Text(
                                formatCents(c.totalCents),
                                style: theme.textTheme.titleSmall?.copyWith(fontFeatures: _tabular),
                              ),
                              onTap: () => _openReceipts(context, _lastDays(_days), c.phone),
                            ),
                          ],
                        ],
                      ),
              ),
            ],
          );
        }, () => ref.invalidate(_customersProvider(_days))),
      ],
    );
  }
}

// Products -------------------------------------------------------------------------

final _productsProvider = FutureProvider.autoDispose.family<List<ProductInsight>, int>(
  (ref, days) => ref.watch(insightsApiProvider).products(days: days),
);

class _ProductsTab extends ConsumerStatefulWidget {
  const _ProductsTab();

  @override
  ConsumerState<_ProductsTab> createState() => _ProductsTabState();
}

class _ProductsTabState extends ConsumerState<_ProductsTab> {
  var _days = 30;
  Pace? _pace;

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(licenseInfoProvider).has(Feature.productInsights)) {
      return const LockedInsight(
        feature: Feature.productInsights,
        title: 'Product insights',
        about: 'Which products move fast, which are slow, and how long each delivery takes to sell.',
      );
    }
    final theme = Theme.of(context);
    final data = ref.watch(_productsProvider(_days));
    return PageBody(
      maxWidth: 1100,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Products', style: theme.textTheme.headlineSmall),
            _Periods(days: _days, onChanged: (d) => setState(() => _days = d)),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('All'),
              selected: _pace == null,
              showCheckmark: false,
              onSelected: (_) => setState(() => _pace = null),
            ),
            for (final p in [Pace.fast, Pace.steady, Pace.slow, Pace.notSelling])
              ChoiceChip(
                label: Text(p.label),
                selected: _pace == p,
                showCheckmark: false,
                onSelected: (_) => setState(() => _pace = p),
              ),
          ],
        ),
        const SizedBox(height: 16),
        _async(data, (all) {
          final items = all.where((p) => p.pace != Pace.idle && (_pace == null || p.pace == _pace)).toList();
          if (items.isEmpty) return const ListTile(title: Text('No products match.'));
          return Card(
            child: Column(
              children: [
                for (final (i, p) in items.indexed) ...[if (i > 0) const Divider(height: 1), _ProductRow(p)],
              ],
            ),
          );
        }, () => ref.invalidate(_productsProvider(_days))),
      ],
    );
  }
}

PillTone _paceTone(Pace p) => switch (p) {
  Pace.fast => PillTone.success,
  Pace.slow => PillTone.warning,
  Pace.notSelling => PillTone.danger,
  _ => PillTone.neutral,
};

class _ProductRow extends StatelessWidget {
  const _ProductRow(this.p);

  final ProductInsight p;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final parts = [
      '${p.perDay.toStringAsFixed(p.perDay < 10 ? 1 : 0)}/day',
      '${formatQty(p.onHand)} on hand',
      if (p.daysOfCover != null) 'lasts ${_days(p.daysOfCover!)}',
      if (p.pace == Pace.notSelling && p.daysSinceSale != null) 'last sold ${_days(p.daysSinceSale!)} ago',
      if (p.pace == Pace.notSelling && p.daysSinceSale == null) 'never sold',
      if (p.avgDaysToSell != null) 'a delivery sells in ${_days(p.avgDaysToSell!)}',
    ];
    return InkWell(
      onTap: () => _showDeliveries(context, p),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.name, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(parts.join(' · '), style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                  if (p.currentSoldShare != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(value: p.currentSoldShare, minHeight: 6),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${(p.currentSoldShare! * 100).round()}% of the oldest delivery sold'
                          '${p.currentDays == null ? '' : ' in ${_days(p.currentDays!)}'}',
                          style: theme.textTheme.labelSmall?.copyWith(color: muted),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            StatusPill(p.pace.label, tone: _paceTone(p.pace)),
          ],
        ),
      ),
    );
  }
}

/// Drill-down: a product's deliveries and how long each took to sell.
void _showDeliveries(BuildContext context, ProductInsight p) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => FractionallySizedBox(heightFactor: 0.75, child: _Deliveries(p)),
  );
}

final _deliveriesProvider = FutureProvider.autoDispose.family<List<Delivery>, String>(
  (ref, id) => ref.watch(insightsApiProvider).deliveries(id),
);

class _Deliveries extends ConsumerWidget {
  const _Deliveries(this.p);

  final ProductInsight p;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text(p.name, style: theme.textTheme.headlineSmall),
        Text('Deliveries in the last 6 months, newest first', style: TextStyle(color: muted)),
        const SizedBox(height: 12),
        _async(ref.watch(_deliveriesProvider(p.id)), (items) {
          if (items.isEmpty) return const ListTile(title: Text('No deliveries recorded.'));
          return Column(
            children: [
              for (final d in items)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                d.opening
                                    ? 'Stock already on the shelf'
                                    : 'Received ${_date(d.receivedAt)} · ${formatQty(d.qty)} units',
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            if (d.soldOutAt != null)
                              StatusPill('Sold in ${_days(d.timeToSell!.inHours / 24)}', tone: PillTone.success)
                            else
                              StatusPill('${formatQty(d.remaining)} left'),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(value: d.qty == 0 ? 0 : d.sold / d.qty, minHeight: 6),
                        ),
                        if (d.expiry != null) ...[
                          const SizedBox(height: 6),
                          Text('Expires ${_date(d.expiry!)}', style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          );
        }, () => ref.invalidate(_deliveriesProvider(p.id))),
      ],
    );
  }
}

// Expiring -------------------------------------------------------------------------

final _expiringProvider = FutureProvider.autoDispose<List<ExpiringStock>>(
  (ref) => ref.watch(insightsApiProvider).expiring(days: 30),
);

class _ExpiringTab extends ConsumerWidget {
  const _ExpiringTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(licenseInfoProvider).has(Feature.expiryTracking)) {
      return const LockedInsight(
        feature: Feature.expiryTracking,
        title: 'Expiring stock',
        about: 'Record expiry dates when you receive food, and see what to sell first or pull from the shelf.',
      );
    }
    final theme = Theme.of(context);
    final data = ref.watch(_expiringProvider);
    return PageBody(
      maxWidth: 900,
      children: [
        Text('Expiring stock', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Dated deliveries still on the shelf that expire within 30 days. Add expiry dates when receiving stock.',
          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        _async(data, (items) {
          if (items.isEmpty) {
            return const EmptyState(
              icon: Icons.event_available_outlined,
              title: 'Nothing expiring soon',
              message: 'No dated stock expires in the next 30 days.',
            );
          }
          final atRisk = items.fold<int>(0, (a, e) => a + (e.remaining * e.costCents).round());
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${items.length} ${items.length == 1 ? 'batch' : 'batches'} · ${formatCents(atRisk)} at cost',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Card(
                child: Column(
                  children: [
                    for (final (i, e) in items.indexed) ...[
                      if (i > 0) const Divider(height: 1),
                      ListTile(
                        title: Text(e.name),
                        subtitle: Text('${formatQty(e.remaining)} left · expires ${_date(e.expiryDate)}'),
                        trailing: StatusPill(
                          e.expired
                              ? 'Expired'
                              : e.daysLeft == 0
                              ? 'Today'
                              : '${e.daysLeft} ${e.daysLeft == 1 ? 'day' : 'days'}',
                          tone: e.daysLeft <= 0
                              ? PillTone.danger
                              : e.daysLeft <= 3
                              ? PillTone.warning
                              : PillTone.neutral,
                        ),
                        onTap: () => context.push('/products/${e.productId}'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        }, () => ref.invalidate(_expiringProvider)),
      ],
    );
  }
}

// Receipts -------------------------------------------------------------------------

/// Opens the receipts tab's search as a page, pre-filled.
void _openReceipts(BuildContext context, DayRange range, String q) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text('Receipts · $q')),
        body: _ReceiptsTab(initialQuery: q, initialRange: range),
      ),
    ),
  );
}

class _ReceiptsTab extends ConsumerStatefulWidget {
  const _ReceiptsTab({this.initialQuery = '', this.initialRange});

  final String initialQuery;
  final DayRange? initialRange;

  @override
  ConsumerState<_ReceiptsTab> createState() => _ReceiptsTabState();
}

class _ReceiptsTabState extends ConsumerState<_ReceiptsTab> {
  late final _q = TextEditingController(text: widget.initialQuery);
  late DayRange _range = widget.initialRange ?? DayRange.today();
  var _label = 'Today';
  final _items = <Sale>[];
  var _loading = false;
  var _more = true;
  String? _error;

  static const _page = 50;

  @override
  void initState() {
    super.initState();
    if (widget.initialRange != null) _label = 'Period';
    _load(reset: true);
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _items.clear();
        _more = true;
      }
    });
    try {
      final page = await ref
          .read(salesApiProvider)
          .search(_range, q: _q.text.trim(), limit: _page, offset: reset ? 0 : _items.length);
      if (!mounted) return;
      setState(() {
        _items.addAll(page);
        _more = page.length == _page;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _pick(String label, int days) {
    final archive = ref.read(licenseInfoProvider).has(Feature.receiptArchive);
    if (days > 2 && !archive) {
      showContactSupport(context, ref.read(licenseInfoProvider), feature: Feature.receiptArchive);
      return;
    }
    final today = DayRange.today();
    setState(() {
      _label = label;
      _range = switch (days) {
        1 => today,
        2 => today.previous,
        _ => _lastDays(days),
      };
    });
    _load(reset: true);
  }

  Future<void> _open(Sale header) async {
    final api = ref.read(salesApiProvider);
    try {
      final sale = await api.get(header.id);
      await api.recordCopy(header.id, reason: 'Viewed in the receipt archive');
      if (!mounted) return;
      final settings = ref.read(settingsApiProvider);
      await showReceiptDialog(
        context,
        sale,
        copy: true,
        onPrint: () async {
          // Office printers: an 80 mm strip through the print dialog.
          try {
            final header = await settings.receipt();
            final lines = layoutReceipt(sale, header, columns: columnsFor(80), copy: true);
            final title = 'Receipt ${sale.receiptNo} (copy)';
            if (!await printReceiptWithDialog(lines, paperMm: 80, title: title)) return 'Printing was cancelled.';
            unawaited(
              api.recordCopy(sale.id, reason: 'Printed from the receipt archive').then((_) {}, onError: (_) {}),
            );
            return null;
          } on ApiException catch (e) {
            return e.message;
          } catch (e) {
            return 'Couldn’t print: $e';
          }
        },
      );
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final archive = ref.watch(licenseInfoProvider).has(Feature.receiptArchive);
    return PageBody(
      maxWidth: 900,
      children: [
        if (widget.initialRange == null) ...[
          Text('Receipts', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(
            archive
                ? 'Every receipt is kept. Opening a copy is logged for auditing.'
                : 'Today’s and yesterday’s receipts. Older ones are in the receipt archive.',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (label, days) in const [
                ('Today', 1),
                ('Yesterday', 2),
                ('7 days', 7),
                ('30 days', 30),
                ('90 days', 90),
              ])
                ChoiceChip(
                  avatar: days > 2 && !archive ? const Icon(Icons.lock_outline, size: 16) : null,
                  label: Text(label),
                  selected: _label == label,
                  showCheckmark: false,
                  onSelected: (_) => _pick(label, days),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _q,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _load(reset: true),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Receipt number, customer phone or name, cashier',
            suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward), onPressed: () => _load(reset: true)),
          ),
        ),
        const SizedBox(height: 12),
        if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!)),
        Card(
          child: Column(
            children: [
              if (_items.isEmpty && !_loading) const ListTile(title: Text('No receipts found.')),
              for (final (i, s) in _items.indexed) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  title: Text('#${s.receiptNo} · ${formatCents(s.totalCents)}'),
                  subtitle: Text(
                    '${formatDate(s.createdAt)}, ${formatTime(s.createdAt)} · ${s.cashierName}'
                    '${s.customerPhone.isEmpty ? '' : ' · ${s.customerName.isEmpty ? s.customerPhone : s.customerName}'}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(s),
                ),
              ],
              if (_loading) const Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()),
              if (_more && _items.isNotEmpty && !_loading) TextButton(onPressed: _load, child: const Text('Load more')),
            ],
          ),
        ),
      ],
    );
  }
}
