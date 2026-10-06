import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/models.dart';
import '../providers.dart';
import '../ui/cards.dart';
import '../ui/format.dart';
import '../ui/motion.dart';
import 'shell.dart';

/// Series colours for the two apps (checked for contrast on both themes).
Color posColour(BuildContext c) =>
    Theme.of(c).brightness == Brightness.dark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488);
Color inventoryColour(BuildContext c) =>
    Theme.of(c).brightness == Brightness.dark ? const Color(0xFF8098F9) : const Color(0xFF444CE7);

class OverviewPage extends ConsumerWidget {
  const OverviewPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(overviewProvider);
    return AsyncBody(
      value: overview,
      onRetry: () => refreshAll(ref),
      builder: (o) => ConsolePage(
        children: [
          FadeSlideIn(child: _StatusHero(o)),
          const SizedBox(height: 16),
          TileGrid(
            children: [
              KpiTile(
                label: 'Shops up',
                value: o.up,
                icon: Icons.storefront_outlined,
                caption: '${o.total} registered${o.pending > 0 ? ' · ${o.pending} not connected' : ''}',
                tone: o.down > 0 ? StatusColors.down(context) : StatusColors.up(context),
              ),
              KpiTile(
                label: 'Using POS now',
                value: o.users.activePos,
                icon: Icons.point_of_sale_outlined,
                caption: '${o.users.todayPos} today · ${o.accountsPos} accounts',
                tone: posColour(context),
              ),
              KpiTile(
                label: 'Using Inventory now',
                value: o.users.activeInventory,
                icon: Icons.inventory_2_outlined,
                caption: '${o.users.todayInventory} today · ${o.accountsInventory} accounts',
                tone: inventoryColour(context),
              ),
              KpiTile(
                label: 'Sales today',
                value: o.users.salesToday,
                icon: Icons.receipt_long_outlined,
                caption: 'Receipts across all shops',
                format: thousands,
              ),
              KpiTile(
                label: 'Uptime, 30 days',
                value: (o.uptime30d ?? 0) * 100,
                icon: Icons.monitor_heart_outlined,
                caption: o.uptime30d == null ? 'No data yet' : 'Average across shops',
                format: (v) => o.uptime30d == null ? '—' : pct(v / 100),
                tone: StatusColors.up(context),
              ),
              KpiTile(
                label: 'Pro shops',
                value: o.pro,
                icon: Icons.workspace_premium_outlined,
                caption: o.locked + o.inGrace == 0
                    ? '${o.basic} on Basic · all paid up'
                    : '${o.basic} on Basic · ${o.inGrace} overdue · ${o.locked} locked',
                tone: o.locked > 0 ? StatusColors.down(context) : (o.inGrace > 0 ? StatusColors.warn(context) : null),
              ),
              KpiTile(
                label: 'Errors, 24 h',
                value: o.networkErrors24h + o.crashes24h,
                icon: Icons.bug_report_outlined,
                caption: '${o.networkErrors24h} network · ${o.crashes24h} crashes',
                format: thousands,
                tone: o.crashes24h > 0 ? StatusColors.down(context) : StatusColors.warn(context),
              ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, c) {
              final chart = FadeSlideIn(index: 6, child: _UsageChart(o.daily));
              final incidents = FadeSlideIn(index: 7, child: _Incidents(o));
              if (c.maxWidth < 900) return Column(children: [chart, const SizedBox(height: 16), incidents]);
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: chart),
                  const SizedBox(width: 16),
                  Expanded(flex: 2, child: incidents),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          FadeSlideIn(
            index: 8,
            child: SectionCard(
              title: 'Top errors this week',
              subtitle: 'Grouped by message, most frequent first',
              action: TextButton(onPressed: () => context.go('/errors'), child: const Text('All errors')),
              padded: false,
              child: o.topErrors.isEmpty
                  ? const _Empty('No errors reported this week.')
                  : Column(children: [for (final e in o.topErrors) ErrorRow(e)]),
            ),
          ),
        ],
      ),
    );
  }
}

/// A banner saying whether everything is fine, coloured to match.
class _StatusHero extends StatelessWidget {
  const _StatusHero(this.o);

  final Overview o;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bad = o.down > 0;
    final colour = bad
        ? StatusColors.down(context)
        : (o.total == 0 ? StatusColors.pending(context) : StatusColors.up(context));
    final title = switch ((o.total, o.down)) {
      (0, _) => 'No shops yet',
      (_, 0) => 'All shops are up',
      (_, 1) => '1 shop is down',
      (_, final n) => '$n shops are down',
    };
    final subtitle = switch ((o.total, o.down)) {
      (0, _) => 'Add a shop, then put its token in the shop server’s settings.',
      (_, 0) => '${o.up} of ${o.total} reporting normally${o.pending > 0 ? ', ${o.pending} waiting to connect' : ''}.',
      _ => o.open.map((x) => '${x.installationName} (${span(x.duration)})').join(' · '),
    };
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colour.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          PulseDot(color: colour, pulse: bad, size: 14),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          if (bad) ...[
            const SizedBox(width: 12),
            FilledButton.tonal(onPressed: () => context.go('/shops'), child: const Text('View shops')),
          ],
        ],
      ),
    );
  }
}

/// Peak people using each app per day, two lines with a legend.
class _UsageChart extends StatelessWidget {
  const _UsageChart(this.days);

  final List<DayUsage> days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant);
    final top = math.max(4, days.fold<int>(0, (a, d) => math.max(a, math.max(d.peakPos, d.peakInventory)))) * 1.2;
    LineChartBarData line(Color colour, int Function(DayUsage) y) => LineChartBarData(
      spots: [for (final (i, d) in days.indexed) FlSpot(i.toDouble(), y(d).toDouble())],
      isCurved: true,
      preventCurveOverShooting: true,
      color: colour,
      barWidth: 2.5,
      dotData: const FlDotData(show: false),
      belowBarData: BarAreaData(show: true, color: colour.withValues(alpha: 0.08)),
    );
    Widget key(Color c, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 6),
        Text(label, style: theme.textTheme.bodySmall),
      ],
    );
    return SectionCard(
      title: 'People using the apps',
      subtitle: 'Most at once each day, last 14 days, all shops',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(spacing: 16, children: [key(posColour(context), 'POS'), key(inventoryColour(context), 'Inventory')]),
          const SizedBox(height: 16),
          SizedBox(
            height: 200,
            child: days.isEmpty
                ? const _Empty('No usage yet.')
                : LineChart(
                    duration: const Duration(milliseconds: 600),
                    LineChartData(
                      minY: 0,
                      maxY: top,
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
                            reservedSize: 28,
                            interval: top / 4,
                            getTitlesWidget: (v, m) =>
                                v >= top * 0.99 ? const SizedBox.shrink() : Text('${v.round()}', style: muted),
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 22,
                            interval: 1,
                            getTitlesWidget: (v, m) {
                              final i = v.toInt();
                              if (i < 0 || i >= days.length || (days.length - 1 - i) % 3 != 0) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(i == days.length - 1 ? 'Today' : day(days[i].date), style: muted),
                              );
                            },
                          ),
                        ),
                      ),
                      lineTouchData: LineTouchData(
                        touchTooltipData: LineTouchTooltipData(
                          getTooltipColor: (_) => scheme.inverseSurface,
                          getTooltipItems: (spots) => [
                            for (final s in spots)
                              LineTooltipItem(
                                '${s.barIndex == 0 ? 'POS' : 'Inventory'}: ${s.y.round()}',
                                TextStyle(color: scheme.onInverseSurface, fontSize: 12),
                              ),
                          ],
                        ),
                      ),
                      lineBarsData: [
                        line(posColour(context), (d) => d.peakPos),
                        line(inventoryColour(context), (d) => d.peakInventory),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Incidents extends StatelessWidget {
  const _Incidents(this.o);

  final Overview o;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'Outages',
      subtitle: o.open.isEmpty ? 'Nothing is down right now' : '${o.open.length} ongoing',
      padded: false,
      child: o.recent.isEmpty
          ? const _Empty('No outages recorded. 🎉')
          : Column(
              children: [
                for (final x in o.recent) IncidentRow(x, onTap: () => context.go('/shops/${x.installationId}')),
                const SizedBox(height: 8),
              ],
            ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Center(
      child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
    ),
  );
}
