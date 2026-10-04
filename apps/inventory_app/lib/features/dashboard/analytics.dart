import 'dart:math' as math;

import 'package:core/core.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

final _todayProvider = FutureProvider.autoDispose<SalesSummary>(
  (ref) => ref.watch(salesApiProvider).summary(DayRange.today()),
);

final _yesterdayProvider = FutureProvider.autoDispose<SalesSummary>((ref) {
  final today = DayRange.today();
  return ref.watch(salesApiProvider).summary(DayRange(today.from.subtract(const Duration(days: 1)), today.from));
});

final _dailyProvider = FutureProvider.autoDispose<List<DayTotal>>(
  (ref) => ref.watch(reportsApiProvider).daily(days: 14),
);

final _topProvider = FutureProvider.autoDispose<List<TopProduct>>((ref) {
  final now = DateTime.now();
  return ref.watch(reportsApiProvider).topProducts(DayRange(now.subtract(const Duration(days: 7)), now), limit: 6);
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
  for (final p in [_todayProvider, _yesterdayProvider, _dailyProvider, _topProvider, _stockValueProvider]) {
    ref.invalidate(p);
  }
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

class SalesAnalytics extends StatelessWidget {
  const SalesAnalytics({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 900;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Kpis(),
            const SizedBox(height: 16),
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
            const _ForecastCard(),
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
    final today = ref.watch(_todayProvider).value;
    final yesterday = ref.watch(_yesterdayProvider).value;
    final value = ref.watch(_stockValueProvider).value;
    final low = ref.watch(_lowStockProvider).value;

    String vsYesterday() {
      if (today == null || yesterday == null) return '…';
      if (yesterday.totalCents == 0) return today.totalCents == 0 ? 'No sales yet' : 'Nothing sold yesterday';
      final change = (today.totalCents - yesterday.totalCents) / yesterday.totalCents * 100;
      return '${change >= 0 ? '+' : '−'}${change.abs().toStringAsFixed(0)}% vs yesterday so far';
    }

    return StatGrid(
      children: [
        StatCard(
          label: 'Sales today',
          value: today == null ? '…' : formatCents(today.totalCents),
          icon: Icons.payments_outlined,
          caption: vsYesterday(),
        ),
        StatCard(
          label: 'Transactions',
          value: today == null ? '…' : '${today.saleCount}',
          icon: Icons.receipt_long_outlined,
          caption: today == null || today.saleCount == 0
              ? 'No sales yet today'
              : 'Avg ${formatCents(today.totalCents ~/ today.saleCount)}'
                    '${today.discountCents > 0 ? ' · ${formatCents(today.discountCents)} discounts' : ''}',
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

/// Revenue per day: one series, one hue, no legend (the title names it).
class _DailyChart extends ConsumerWidget {
  const _DailyChart();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final daily = ref.watch(_dailyProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant);
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    final days = daily.value;
    final total = days?.fold<int>(0, (a, d) => a + d.totalCents) ?? 0;
    return _ChartCard(
      title: 'Sales, last 14 days',
      subtitle: days == null ? 'Daily revenue' : '${formatCents(total)} in total · daily revenue',
      child: days == null
          ? _loading(daily)
          : SizedBox(
              height: 220,
              child: () {
                final maxY = days.map((d) => d.totalCents).fold<int>(0, math.max);
                final top = maxY == 0 ? 100.0 : maxY * 1.15;
                return BarChart(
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
                            // Every other day, plus today, keeps labels from colliding.
                            if (i < 0 || i >= days.length || (i.isOdd && i != days.length - 1)) {
                              return const SizedBox.shrink();
                            }
                            final d = days[i].day;
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(i == days.length - 1 ? 'Today' : '${d.day}', style: muted),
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
                          final d = days[group.x];
                          return BarTooltipItem(
                            '${weekdays[d.day.weekday - 1]} ${d.day.day}/${d.day.month}\n',
                            TextStyle(color: scheme.onInverseSurface, fontSize: 12),
                            children: [
                              TextSpan(
                                text: formatCents(d.totalCents),
                                style: TextStyle(color: scheme.onInverseSurface, fontWeight: FontWeight.w700),
                              ),
                              TextSpan(
                                text: '\n${d.saleCount} ${d.saleCount == 1 ? 'sale' : 'sales'}',
                                style: TextStyle(color: scheme.onInverseSurface, fontSize: 11),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    barGroups: [
                      for (final (i, d) in days.indexed)
                        BarChartGroupData(
                          x: i,
                          barRods: [
                            BarChartRodData(
                              toY: d.totalCents.toDouble(),
                              width: 16,
                              color: chartColor(context),
                              // Rounded data end, square at the baseline.
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                            ),
                          ],
                        ),
                    ],
                  ),
                );
              }(),
            ),
    );
  }
}

/// Best sellers by revenue, drawn as inline bars with the value in text ink.
class _TopSellers extends ConsumerWidget {
  const _TopSellers();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final top = ref.watch(_topProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final items = top.value;
    return _ChartCard(
      title: 'Top sellers',
      subtitle: 'Revenue, last 7 days',
      child: items == null
          ? _loading(top)
          : items.isEmpty
          ? SizedBox(
              height: 120,
              child: Center(
                child: Text('No sales yet', style: TextStyle(color: scheme.onSurfaceVariant)),
              ),
            )
          : Column(
              children: [
                for (final t in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: InkWell(
                      onTap: () => context.push('/products/${t.productId}'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(t.name, style: theme.textTheme.bodyMedium, overflow: TextOverflow.ellipsis),
                              ),
                              Text(
                                formatCents(t.revenueCents),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          LayoutBuilder(
                            builder: (context, c) {
                              final frac = t.revenueCents / items.first.revenueCents;
                              return Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  width: math.max(4, c.maxWidth * frac),
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: chartColor(context),
                                    borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                                  ),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${formatQty(t.qty)} sold',
                            style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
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
