import 'dart:math' as math;

import 'package:core/core.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'dashboard_filter.dart';
import 'live_feed.dart';

// Sales figures follow the dashboard filter; stock figures don't depend on time.

final _summaryProvider = FutureProvider.autoDispose<SalesSummary>((ref) {
  final f = ref.watch(dashboardFilterProvider);
  return ref.watch(salesApiProvider).summary(f.range, locationId: f.locationId);
});

/// The stretch before the filter's range. For "today" that is yesterday up
/// to this time of day, so the comparison is like for like.
final _previousProvider = FutureProvider.autoDispose<SalesSummary>((ref) {
  final f = ref.watch(dashboardFilterProvider);
  var previous = f.range.previous;
  if (f.period == DashboardPeriod.today) {
    const day = Duration(days: 1);
    previous = DayRange(f.range.from.subtract(day), DateTime.now().subtract(day));
  }
  return ref.watch(salesApiProvider).summary(previous, locationId: f.locationId);
});

final _dailyProvider = FutureProvider.autoDispose<List<DayTotal>>((ref) {
  final f = ref.watch(dashboardFilterProvider);
  return ref.watch(reportsApiProvider).daily(days: f.chartDays, locationId: f.locationId);
});

final _hourlyProvider = FutureProvider.autoDispose<List<HourTotal>>((ref) {
  final f = ref.watch(dashboardFilterProvider);
  return ref.watch(reportsApiProvider).hourly(f.range, locationId: f.locationId);
});

final _byCashierProvider = FutureProvider.autoDispose<List<GroupTotal>>((ref) {
  final f = ref.watch(dashboardFilterProvider);
  return ref.watch(reportsApiProvider).byCashier(f.range, locationId: f.locationId);
});

final _byLocationProvider = FutureProvider.autoDispose<List<GroupTotal>>((ref) {
  final f = ref.watch(dashboardFilterProvider);
  return ref.watch(reportsApiProvider).byLocation(f.range, locationId: f.locationId);
});

final _topProvider = FutureProvider.autoDispose<List<TopProduct>>((ref) {
  final f = ref.watch(dashboardFilterProvider);
  return ref.watch(reportsApiProvider).topProducts(f.range, limit: 6, locationId: f.locationId);
});

final _stockValueProvider = FutureProvider.autoDispose<StockValue>((ref) => ref.watch(reportsApiProvider).stockValue());

final _forecastProvider = FutureProvider.autoDispose<List<StockForecast>>(
  (ref) => ref.watch(reportsApiProvider).forecast(days: 28, cover: 14),
);

final _lowStockProvider = FutureProvider.autoDispose<StockSummary>(
  (ref) async => (await ref.watch(inventoryApiProvider).levels(filter: StockFilter.low, limit: 1)).summary,
);

/// Refreshes every dashboard figure (after a pull-to-refresh or on a timer).
void refreshAnalytics(WidgetRef ref) {
  for (final p in [_summaryProvider, _previousProvider]) {
    ref.invalidate(p);
  }
  ref.invalidate(_dailyProvider);
  ref.invalidate(_hourlyProvider);
  for (final p in [_byCashierProvider, _byLocationProvider]) {
    ref.invalidate(p);
  }
  ref.invalidate(_topProvider);
  ref.invalidate(_stockValueProvider);
  ref.invalidate(_forecastProvider);
  ref.invalidate(_lowStockProvider);
}

/// Validated single-series chart color (dataviz check: lightness band,
/// chroma floor and 3:1 contrast against each theme's card surface).
Color chartColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? const Color(0xFF10A596) : const Color(0xFF0D9488);

/// Short money for axes: 1,250 → 1.3k, 2,400,000 → 2.4M.
String compactCents(int cents) {
  final v = cents / 100;
  if (v >= 1e6) return '${(v / 1e6).toStringAsFixed(v >= 1e7 ? 0 : 1)}M';
  if (v >= 1e3) return '${(v / 1e3).toStringAsFixed(v >= 1e4 ? 0 : 1)}k';
  return v.toStringAsFixed(0);
}

/// "8 am", "12 pm", "11 pm".
String hourLabel(int h) => switch (h) {
  0 => '12 am',
  12 => '12 pm',
  < 12 => '$h am',
  _ => '${h - 12} pm',
};

class SalesAnalytics extends StatelessWidget {
  const SalesAnalytics({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 900;
        final widest = c.maxWidth >= 1200;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const DashboardFilterBar(),
            const SizedBox(height: 16),
            const _Kpis(),
            const SizedBox(height: 16),
            // On phones the live feed comes straight after the headline figures.
            if (!wide) ...[const LiveFeedCard(), const SizedBox(height: 16)],
            if (wide)
              // Top-aligned: the chart can't report an intrinsic height.
              const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: _DailyChart()),
                  SizedBox(width: 16),
                  Expanded(flex: 2, child: _TopSellers()),
                ],
              )
            else ...[
              const _DailyChart(),
              const SizedBox(height: 16),
              const _TopSellers(),
            ],
            const SizedBox(height: 16),
            if (wide)
              const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: _HourlyChart()),
                  SizedBox(width: 16),
                  Expanded(flex: 2, child: _BreakdownCard()),
                ],
              )
            else ...[
              const _HourlyChart(),
              const SizedBox(height: 16),
              const _BreakdownCard(),
            ],
            const SizedBox(height: 16),
            if (widest)
              const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: LiveFeedCard()),
                  SizedBox(width: 16),
                  Expanded(flex: 3, child: _ForecastCard()),
                ],
              )
            else ...[
              if (wide) ...[const LiveFeedCard(), const SizedBox(height: 16)],
              const _ForecastCard(),
            ],
          ],
        );
      },
    );
  }
}

class _Kpis extends ConsumerWidget {
  const _Kpis();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(dashboardFilterProvider);
    final current = ref.watch(_summaryProvider).value;
    final previous = ref.watch(_previousProvider).value;
    final value = ref.watch(_stockValueProvider).value;
    final low = ref.watch(_lowStockProvider).value;

    String change() {
      if (current == null || previous == null) return '…';
      if (previous.totalCents == 0) {
        return current.totalCents == 0 ? 'No sales ${filter.label}' : 'Nothing sold in the period before';
      }
      final pct = (current.totalCents - previous.totalCents) / previous.totalCents * 100;
      return '${pct >= 0 ? '+' : '−'}${pct.abs().toStringAsFixed(0)}% ${filter.comparison}';
    }

    return StatGrid(
      children: [
        StatCard(
          label: filter.title,
          value: current == null ? '…' : formatCents(current.totalCents),
          icon: Icons.payments_outlined,
          caption: change(),
        ),
        StatCard(
          label: 'Transactions',
          value: current == null ? '…' : '${current.saleCount}',
          icon: Icons.receipt_long_outlined,
          caption: current == null || current.saleCount == 0
              ? 'No sales ${filter.label}'
              : 'Avg ${formatCents(current.totalCents ~/ current.saleCount)}'
                    '${current.discountCents > 0 ? ' · ${formatCents(current.discountCents)} discounts' : ''}',
        ),
        StatCard(
          label: 'Stock value',
          value: value == null ? '…' : formatCents(value.costCents),
          icon: Icons.inventory_outlined,
          caption: value == null ? 'At cost' : 'At cost · ${formatCents(value.retailCents)} at shelf price',
        ),
        StatCard(
          label: 'Low stock',
          value: low == null ? '…' : '${low.low}',
          icon: Icons.trending_down,
          caption: low == null ? '' : (low.out > 0 ? '${low.out} out of stock' : 'Nothing has run out'),
        ),
      ],
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.title, required this.subtitle, required this.child, this.action});

  final String title;
  final String subtitle;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                ?action,
              ],
            ),
            const SizedBox(height: 20),
            child,
          ],
        ),
      ),
    );
  }
}

Widget _loading(AsyncValue<Object?> v, {double height = 220}) => SizedBox(
  height: height,
  child: Center(
    child: v.hasError
        ? Text(v.error is ApiException ? (v.error! as ApiException).message : '${v.error}')
        : const CircularProgressIndicator(),
  ),
);

Widget _nothing(BuildContext context, String text, {double height = 120}) => SizedBox(
  height: height,
  child: Center(
    child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
  ),
);

/// One series of money bars: one hue, no legend (the card title names it).
/// Rounded data end, square at the baseline. Axis labels thin out so about
/// fourteen fit however many bars there are.
class _Bars extends StatelessWidget {
  const _Bars({required this.cents, required this.label, required this.tooltip});

  final List<int> cents;

  /// Axis label under bar [i].
  final String Function(int i) label;

  /// Tooltip lines for bar [i]: a heading, then details.
  final List<String> Function(int i) tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant);
    final maxY = cents.fold<int>(0, math.max);
    final top = maxY == 0 ? 100.0 : maxY * 1.15;
    final step = (cents.length / 14).ceil().clamp(1, cents.length);
    final last = cents.length - 1;
    final width = (280 / cents.length).clamp(4.0, 16.0);

    return SizedBox(
      height: 220,
      child: BarChart(
        BarChartData(
          maxY: top,
          alignment: BarChartAlignment.spaceAround,
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            drawVerticalLine: false,
            horizontalInterval: top / 4,
            getDrawingHorizontalLine: (_) => FlLine(color: scheme.outlineVariant, strokeWidth: 1),
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 40,
                interval: top / 4,
                getTitlesWidget: (v, meta) =>
                    v >= top * 0.99 ? const SizedBox.shrink() : Text(compactCents(v.round()), style: muted),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 24,
                getTitlesWidget: (v, meta) {
                  final i = v.toInt();
                  // Count back from the last bar so it always has a label.
                  if (i < 0 || i > last || (last - i) % step != 0) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(label(i), style: muted),
                  );
                },
              ),
            ),
          ),
          barTouchData: BarTouchData(
            touchTooltipData: BarTouchTooltipData(
              getTooltipColor: (_) => scheme.inverseSurface,
              tooltipBorderRadius: BorderRadius.circular(6),
              getTooltipItem: (group, _, rod, _) {
                final lines = tooltip(group.x);
                return BarTooltipItem(
                  '${lines.first}\n',
                  TextStyle(color: scheme.onInverseSurface, fontSize: 12),
                  children: [
                    for (final (i, line) in lines.skip(1).indexed)
                      TextSpan(
                        text: i == 0 ? line : '\n$line',
                        style: TextStyle(
                          color: scheme.onInverseSurface,
                          fontWeight: i == 0 ? FontWeight.w700 : null,
                          fontSize: i == 0 ? null : 11,
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          barGroups: [
            for (final (i, c) in cents.indexed)
              BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: c.toDouble(),
                    width: width,
                    color: chartColor(context),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Revenue per day for the last two weeks or more.
class _DailyChart extends ConsumerWidget {
  const _DailyChart();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(dashboardFilterProvider);
    final daily = ref.watch(_dailyProvider);
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    final days = daily.value;
    final total = days?.fold<int>(0, (a, d) => a + d.totalCents) ?? 0;
    final charts = ref.watch(licenseInfoProvider).has(Feature.charts);
    return _ChartCard(
      title: 'Sales, last ${filter.chartDays} days',
      subtitle: days == null ? 'Daily revenue' : '${formatCents(total)} in total · daily revenue',
      action: charts ? null : const UpgradeChip(feature: Feature.charts, label: 'Charts: pay more to unlock'),
      child: days == null
          ? _loading(daily)
          : !charts
          ? _Table(
              headers: const ['Day', 'Sales', 'Revenue'],
              rows: [
                for (final (i, d) in days.reversed.take(14).indexed)
                  [
                    i == 0 ? 'Today' : '${weekdays[d.day.weekday - 1]} ${d.day.day}/${d.day.month}',
                    '${d.saleCount}',
                    formatCents(d.totalCents),
                  ],
              ],
            )
          : _Bars(
              cents: [for (final d in days) d.totalCents],
              label: (i) => i == days.length - 1 ? 'Today' : '${days[i].day.day}',
              tooltip: (i) {
                final d = days[i];
                return [
                  '${weekdays[d.day.weekday - 1]} ${d.day.day}/${d.day.month}',
                  formatCents(d.totalCents),
                  '${d.saleCount} ${d.saleCount == 1 ? 'sale' : 'sales'}',
                ];
              },
            ),
    );
  }
}

/// Revenue by hour of the day. Quiet hours at either end are trimmed, but
/// the usual trading day (8 am to 8 pm) always shows.
class _HourlyChart extends ConsumerWidget {
  const _HourlyChart();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(dashboardFilterProvider);
    final hourly = ref.watch(_hourlyProvider);
    final hours = hourly.value;

    HourTotal? busiest;
    List<HourTotal> shown = const [];
    if (hours != null) {
      final sold = hours.where((h) => h.saleCount > 0).toList();
      if (sold.isNotEmpty) busiest = sold.reduce((a, b) => b.totalCents > a.totalCents ? b : a);
      final first = math.min(8, sold.isEmpty ? 8 : sold.first.hour);
      final last = math.max(20, sold.isEmpty ? 20 : sold.last.hour);
      shown = hours.where((h) => h.hour >= first && h.hour <= last).toList();
    }

    final span = filter.days > 1 ? 'A typical day across ${filter.label}' : 'Revenue per hour ${filter.label}';
    final charts = ref.watch(licenseInfoProvider).has(Feature.charts);
    return _ChartCard(
      title: 'Sales by hour',
      subtitle: busiest == null ? span : '$span · busiest at ${hourLabel(busiest.hour)}',
      action: charts ? null : const UpgradeChip(feature: Feature.charts, label: 'Charts: pay more to unlock'),
      child: hours == null
          ? _loading(hourly)
          : !charts
          ? (shown.every((h) => h.saleCount == 0)
                ? _nothing(context, 'No sales ${filter.label}')
                : _Table(
                    headers: const ['Hour', 'Sales', 'Revenue'],
                    rows: [
                      for (final h in shown.where((h) => h.saleCount > 0))
                        [
                          '${hourLabel(h.hour)} – ${hourLabel((h.hour + 1) % 24)}',
                          '${h.saleCount}',
                          formatCents(h.totalCents),
                        ],
                    ],
                  ))
          : _Bars(
              cents: [for (final h in shown) h.totalCents],
              label: (i) => hourLabel(shown[i].hour),
              tooltip: (i) {
                final h = shown[i];
                return [
                  '${hourLabel(h.hour)} – ${hourLabel((h.hour + 1) % 24)}',
                  formatCents(h.totalCents),
                  '${h.saleCount} ${h.saleCount == 1 ? 'sale' : 'sales'}',
                ];
              },
            ),
    );
  }
}

/// Best sellers by revenue, drawn as inline bars with the value in text ink.
class _TopSellers extends ConsumerWidget {
  const _TopSellers();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(dashboardFilterProvider);
    final top = ref.watch(_topProvider);
    final items = top.value;
    final charts = ref.watch(licenseInfoProvider).has(Feature.charts);
    return _ChartCard(
      title: 'Top sellers',
      subtitle: 'Revenue, ${filter.label}',
      child: items == null
          ? _loading(top)
          : items.isEmpty
          ? _nothing(context, 'No sales ${filter.label}')
          : Column(
              children: [
                for (final t in items)
                  _ShareRow(
                    name: t.name,
                    cents: t.revenueCents,
                    fraction: t.revenueCents / items.first.revenueCents,
                    caption: '${formatQty(t.qty)} sold',
                    bar: charts,
                    onTap: () => context.push('/products/${t.productId}'),
                  ),
              ],
            ),
    );
  }
}

/// Sales split per cashier or per location for the filtered period.
class _BreakdownCard extends ConsumerStatefulWidget {
  const _BreakdownCard();

  @override
  ConsumerState<_BreakdownCard> createState() => _BreakdownCardState();
}

class _BreakdownCardState extends ConsumerState<_BreakdownCard> {
  var _byLocation = false;

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(dashboardFilterProvider);
    final groups = ref.watch(_byLocation ? _byLocationProvider : _byCashierProvider);
    final items = groups.value;
    final total = items?.fold<int>(0, (a, g) => a + g.totalCents) ?? 0;
    final charts = ref.watch(licenseInfoProvider).has(Feature.charts);

    return _ChartCard(
      title: _byLocation ? 'Sales by location' : 'Sales by cashier',
      subtitle: 'Share of revenue, ${filter.label}',
      action: SegmentedButton<bool>(
        showSelectedIcon: false,
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        segments: const [
          ButtonSegment(value: false, label: Text('Cashier')),
          ButtonSegment(value: true, label: Text('Location')),
        ],
        selected: {_byLocation},
        onSelectionChanged: (s) => setState(() => _byLocation = s.single),
      ),
      child: items == null
          ? _loading(groups)
          : items.isEmpty
          ? _nothing(context, 'No sales ${filter.label}')
          : Column(
              children: [
                for (final g in items)
                  _ShareRow(
                    name: g.name,
                    cents: g.totalCents,
                    fraction: g.totalCents / items.first.totalCents,
                    caption:
                        '${g.saleCount} ${g.saleCount == 1 ? 'sale' : 'sales'} · ${formatQty(g.itemCount)} items'
                        '${total > 0 ? ' · ${(g.totalCents / total * 100).round()}%' : ''}',
                    bar: charts,
                  ),
              ],
            ),
    );
  }
}

/// A plain table: what plans without charts get instead.
class _Table extends StatelessWidget {
  const _Table({required this.headers, required this.rows});

  final List<String> headers;
  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final head = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );
    const tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
    Widget cell(String text, int i, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(text, textAlign: i == 0 ? TextAlign.left : TextAlign.right, style: style),
    );
    return Table(
      columnWidths: const {0: FlexColumnWidth(2)},
      border: TableBorder(horizontalInside: BorderSide(color: theme.colorScheme.outlineVariant)),
      children: [
        TableRow(children: [for (final (i, h) in headers.indexed) cell(h.toUpperCase(), i, style: head)]),
        for (final r in rows)
          TableRow(children: [for (final (i, v) in r.indexed) cell(v, i, style: i == 0 ? null : tabular)]),
      ],
    );
  }
}

/// A name, its money and a bar sized against the biggest in the list.
class _ShareRow extends StatelessWidget {
  const _ShareRow({
    required this.name,
    required this.cents,
    required this.fraction,
    required this.caption,
    this.onTap,
    this.bar = true,
  });

  /// False on plans without charts: the row is plain text.
  final bool bar;
  final String name;
  final int cents;
  final double fraction;
  final String caption;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(name, style: theme.textTheme.bodyMedium, overflow: TextOverflow.ellipsis),
                ),
                Text(
                  formatCents(cents),
                  style: theme.textTheme.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ],
            ),
            if (bar) ...[
              const SizedBox(height: 4),
              LayoutBuilder(
                builder: (context, c) => Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: math.max(4, c.maxWidth * fraction),
                    height: 8,
                    decoration: BoxDecoration(
                      color: chartColor(context),
                      borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 2),
            Text(caption, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

/// Predicted stock-outs from each product's sales rate over the last 4
/// weeks, with a suggested order to cover the next 2 weeks.
class _ForecastCard extends ConsumerWidget {
  const _ForecastCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final forecast = ref.watch(_forecastProvider);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final items = forecast.value
        ?.where((f) => (f.daysLeft != null && f.daysLeft! <= 21) || f.qty <= f.reorderLevel)
        .take(8)
        .toList();
    const tabular = [FontFeature.tabularFigures()];

    StatusPill daysPill(StockForecast f) {
      final d = f.daysLeft;
      if (f.qty <= 0) return const StatusPill('Out now', tone: PillTone.danger);
      if (d == null) return const StatusPill('Not selling');
      final label = d < 1 ? 'Under a day' : '${d.round()} days';
      return StatusPill(label, tone: d <= 3 ? PillTone.danger : (d <= 7 ? PillTone.warning : PillTone.neutral));
    }

    String runsOut(StockForecast f) {
      final date = f.stockoutDate == null ? null : DateTime.tryParse(f.stockoutDate!);
      if (date == null) return '—';
      const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      return '${date.day} ${months[date.month - 1]}';
    }

    return _ChartCard(
      title: 'Running out soon',
      subtitle: 'Forecast from the last 4 weeks of sales · orders cover the next 2 weeks',
      action: TextButton(onPressed: () => context.go('/stock?filter=low'), child: const Text('View stock')),
      child: items == null
          ? _loading(forecast, height: 120)
          : items.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text('Nothing is expected to run out in the next 3 weeks.', style: TextStyle(color: muted)),
            )
          : LayoutBuilder(
              builder: (context, c) {
                final wide = c.maxWidth >= 640;
                final head = theme.textTheme.labelMedium?.copyWith(color: muted, fontWeight: FontWeight.w600);
                Widget cell(Widget w, {int flex = 2, bool end = true}) => Expanded(
                  flex: flex,
                  child: Align(alignment: end ? Alignment.centerRight : Alignment.centerLeft, child: w),
                );
                return Column(
                  children: [
                    if (wide)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            cell(Text('PRODUCT', style: head), flex: 5, end: false),
                            cell(Text('ON HAND', style: head)),
                            cell(Text('SELLS / DAY', style: head)),
                            cell(Text('LASTS', style: head)),
                            cell(Text('RUNS OUT', style: head)),
                            cell(Text('ORDER', style: head)),
                          ],
                        ),
                      ),
                    for (final (i, f) in items.indexed) ...[
                      if (i > 0 || wide) const Divider(),
                      InkWell(
                        onTap: () => context.push('/products/${f.productId}'),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: wide
                              ? Row(
                                  children: [
                                    cell(
                                      Text(f.name, style: theme.textTheme.titleSmall, overflow: TextOverflow.ellipsis),
                                      flex: 5,
                                      end: false,
                                    ),
                                    cell(Text(formatQty(f.qty), style: const TextStyle(fontFeatures: tabular))),
                                    cell(
                                      Text(
                                        formatQty(double.parse(f.avgDaily.toStringAsFixed(1))),
                                        style: const TextStyle(fontFeatures: tabular),
                                      ),
                                    ),
                                    cell(daysPill(f)),
                                    cell(Text(runsOut(f), style: TextStyle(color: muted))),
                                    cell(
                                      Text(
                                        f.suggestedOrder > 0 ? formatQty(f.suggestedOrder) : '—',
                                        style: theme.textTheme.titleSmall?.copyWith(fontFeatures: tabular),
                                      ),
                                    ),
                                  ],
                                )
                              : Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(f.name, style: theme.textTheme.titleSmall),
                                          Text(
                                            '${formatQty(f.qty)} on hand · sells '
                                            '${f.avgDaily.toStringAsFixed(1)}/day'
                                            '${f.suggestedOrder > 0 ? ' · order ${formatQty(f.suggestedOrder)}' : ''}',
                                            style: theme.textTheme.bodySmall?.copyWith(color: muted),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    daysPill(f),
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }
}
