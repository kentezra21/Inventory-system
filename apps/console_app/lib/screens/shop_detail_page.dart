import 'dart:math' as math;

import 'package:core/core.dart' show ApiException;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/console_api.dart';
import '../api/models.dart';
import '../providers.dart';
import '../ui/cards.dart';
import '../ui/format.dart';
import '../ui/motion.dart';
import 'overview_page.dart' show inventoryColour, posColour;
import 'plan_card.dart';
import 'shell.dart';
import 'shops_page.dart' show BusinessField, TokenReveal;
import 'signup_card.dart';

class ShopDetailPage extends ConsumerWidget {
  const ShopDetailPage({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(shopDetailProvider(id));
    return AsyncBody(
      value: detail,
      onRetry: () => ref.invalidate(shopDetailProvider(id)),
      builder: (d) {
        final s = d.shop;
        return ConsolePage(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => context.go('/shops'),
                icon: const Icon(Icons.arrow_back, size: 18),
                label: const Text('All shops'),
              ),
            ),
            FadeSlideIn(child: _Header(d)),
            const SizedBox(height: 16),
            FadeSlideIn(child: SignupCard(shop: s)),
            const SizedBox(height: 16),
            FadeSlideIn(index: 1, child: PlanCard(detail: d)),
            const SizedBox(height: 16),
            TileGrid(
              children: [
                for (final (label, v) in [
                  ('Uptime, 24 h', d.uptime.h24),
                  ('Uptime, 7 days', d.uptime.d7),
                  ('Uptime, 30 days', d.uptime.d30),
                  ('Uptime, 90 days', d.uptime.d90),
                ])
                  KpiTile(
                    label: label,
                    value: (v ?? 0) * 100,
                    format: (x) => v == null ? '—' : pct(x / 100),
                    icon: Icons.monitor_heart_outlined,
                    tone: v == null || v >= 0.999 ? StatusColors.up(context) : StatusColors.warn(context),
                  ),
                KpiTile(
                  label: 'Downtime, 30 days',
                  value: d.uptime.downtime30d.inMinutes,
                  format: (x) => span(Duration(minutes: x.round())),
                  icon: Icons.timer_off_outlined,
                  caption: '${d.incidents.length} outage${d.incidents.length == 1 ? '' : 's'} on record',
                  tone: StatusColors.down(context),
                ),
                KpiTile(
                  label: 'Sales today',
                  value: s.usage.salesToday,
                  format: thousands,
                  icon: Icons.receipt_long_outlined,
                  caption: '${s.usage.todayPos} on POS · ${s.usage.todayInventory} on Inventory today',
                ),
              ],
            ),
            const SizedBox(height: 16),
            FadeSlideIn(
              index: 6,
              child: SectionCard(
                title: 'Uptime, last 30 days',
                subtitle: 'Each bar is a day: green all up, amber a short dip, red an outage',
                child: UptimeStrip(
                  height: 36,
                  days: [for (final x in d.daily) x.uptime],
                  labels: [for (final x in d.daily) '${day(x.date)}: ${pct(x.uptime)}'],
                ),
              ),
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, c) {
                final usage = FadeSlideIn(index: 7, child: _DailyUsers(d.daily));
                final server = FadeSlideIn(index: 8, child: _Server(s));
                if (c.maxWidth < 900) return Column(children: [usage, const SizedBox(height: 16), server]);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: usage),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: server),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            FadeSlideIn(
              index: 9,
              child: SectionCard(
                title: 'Outages',
                subtitle: 'Most recent first',
                padded: false,
                child: d.incidents.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No outages recorded.')),
                      )
                    : Column(children: [for (final x in d.incidents) IncidentRow(x, showShop: false)]),
              ),
            ),
            const SizedBox(height: 16),
            FadeSlideIn(
              index: 10,
              child: SectionCard(
                title: 'Errors this week',
                subtitle: 'Network failures and crashes from this shop’s apps',
                padded: false,
                child: d.errors.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('No errors this week.')),
                      )
                    : Column(children: [for (final e in d.errors) ErrorRow(e, showShop: false)]),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header(this.d);

  final ShopDetail d;

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final name = TextEditingController(text: d.shop.name);
    final contact = TextEditingController(text: d.shop.contact);
    final business = TextEditingController(text: d.shop.business?.name ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Edit shop'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Shop name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: contact,
              decoration: const InputDecoration(labelText: 'Contact'),
            ),
            const SizedBox(height: 12),
            BusinessField(controller: business),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await _run(
      context,
      () => ref
          .read(consoleApiProvider)
          .updateShop(d.shop.id, name.text.trim(), contact.text.trim(), business: business.text.trim()),
    );
    refreshAll(ref);
  }

  Future<void> _rotate(BuildContext context, WidgetRef ref) async {
    final ok = await _confirm(
      context,
      'Connect by hand with a token?',
      'For servers set up with CONTROL_TOKEN instead of a sign-up code. The shop’s current token stops working at '
          'once; until you put the new one on its server, it shows as down.',
      'New token',
    );
    if (!ok || !context.mounted) return;
    final token = await _run(context, () => ref.read(consoleApiProvider).rotateToken(d.shop.id));
    if (token == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('New token'),
        content: SizedBox(width: 460, child: TokenReveal(token: token)),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done'))],
      ),
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final ok = await _confirm(
      context,
      'Remove ${d.shop.name}?',
      'Its history (uptime, usage and errors) is deleted and its token stops working. This can’t be undone.',
      'Remove',
      danger: true,
    );
    if (!ok || !context.mounted) return;
    final done = await _run(context, () async {
      await ref.read(consoleApiProvider).deleteShop(d.shop.id);
      return true;
    });
    if (done == true && context.mounted) {
      refreshAll(ref);
      context.go('/shops');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final s = d.shop;
    return Wrap(
      spacing: 16,
      runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.name, style: theme.textTheme.headlineSmall),
              if (s.business != null)
                Row(
                  children: [
                    Icon(Icons.business_outlined, size: 16, color: theme.colorScheme.primary),
                    const SizedBox(width: 6),
                    Flexible(child: Text('Part of ${s.business!.name}', style: theme.textTheme.bodyMedium)),
                  ],
                ),
              if (s.contact.isNotEmpty)
                Text(s.contact, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: 6),
              ShopStatusLine(s, large: true),
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => _edit(context, ref),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Edit'),
            ),
            PopupMenuButton<void>(
              tooltip: 'More',
              itemBuilder: (_) => [
                PopupMenuItem(
                  onTap: () => _rotate(context, ref),
                  child: const ListTile(
                    leading: Icon(Icons.key_outlined),
                    title: Text('Connect by hand (token)'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  onTap: () => _remove(context, ref),
                  child: ListTile(
                    leading: Icon(Icons.delete_outline, color: theme.colorScheme.error),
                    title: Text('Remove shop', style: TextStyle(color: theme.colorScheme.error)),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

Future<bool> _confirm(BuildContext context, String title, String body, String action, {bool danger = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error) : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Runs an API call, showing its error in a snackbar. Null on failure.
Future<T?> _run<T>(BuildContext context, Future<T> Function() fn) async {
  try {
    return await fn();
  } on ApiException catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    return null;
  }
}

/// People using each app per day (distinct users), grouped bars.
class _DailyUsers extends StatelessWidget {
  const _DailyUsers(this.days);

  final List<DayUsage> days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant);
    final recent = days.length > 14 ? days.sublist(days.length - 14) : days;
    final top = math.max(4, recent.fold<int>(0, (a, d) => math.max(a, math.max(d.usersPos, d.usersInventory)))) * 1.2;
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
    final total = recent.fold<int>(0, (a, d) => a + d.sales);
    return SectionCard(
      title: 'People using the apps',
      subtitle: 'Different users each day, last 14 days · ${thousands(total)} sales',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(spacing: 16, children: [key(posColour(context), 'POS'), key(inventoryColour(context), 'Inventory')]),
          const SizedBox(height: 16),
          SizedBox(
            height: 200,
            child: BarChart(
              duration: const Duration(milliseconds: 600),
              BarChartData(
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
                      getTitlesWidget: (v, m) {
                        final i = v.toInt();
                        if (i < 0 || i >= recent.length || (recent.length - 1 - i) % 3 != 0) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(i == recent.length - 1 ? 'Today' : day(recent[i].date), style: muted),
                        );
                      },
                    ),
                  ),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) => scheme.inverseSurface,
                    getTooltipItem: (g, _, rod, i) => BarTooltipItem(
                      '${i == 0 ? 'POS' : 'Inventory'}: ${rod.toY.round()}',
                      TextStyle(color: scheme.onInverseSurface, fontSize: 12),
                    ),
                  ),
                ),
                barGroups: [
                  for (final (i, d) in recent.indexed)
                    BarChartGroupData(
                      x: i,
                      barsSpace: 2,
                      barRods: [
                        for (final (v, c) in [
                          (d.usersPos, posColour(context)),
                          (d.usersInventory, inventoryColour(context)),
                        ])
                          BarChartRodData(
                            toY: v.toDouble(),
                            width: 6,
                            color: c,
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                          ),
                      ],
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

/// What the shop's server last said about itself.
class _Server extends StatelessWidget {
  const _Server(this.s);

  final Installation s;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final rows = [
      ('Last heartbeat', s.lastSeenAt == null ? 'Never' : '${when(s.lastSeenAt!)} (${ago(s.lastSeenAt)})'),
      ('Version', s.version.isEmpty ? '—' : s.version),
      (
        'Running since',
        s.startedAt == null ? '—' : '${when(s.startedAt!)} (${span(DateTime.now().difference(s.startedAt!))})',
      ),
      (
        'Database',
        switch (s.dbOk) {
          null => '—',
          true => 'Reachable · ${s.dbLatencyMs?.toStringAsFixed(1) ?? '?'} ms',
          false => 'Unreachable',
        },
      ),
      ('Accounts', '${s.usage.usersPos} can use POS · ${s.usage.usersInventory} can use Inventory'),
      ('Monitored since', s.firstSeenAt == null ? 'Not connected yet' : day(s.firstSeenAt!)),
    ];
    return SectionCard(
      title: 'Server',
      subtitle: 'As of its last heartbeat',
      child: Column(
        children: [
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 130,
                    child: Text(label, style: TextStyle(color: muted)),
                  ),
                  Expanded(child: Text(value)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
