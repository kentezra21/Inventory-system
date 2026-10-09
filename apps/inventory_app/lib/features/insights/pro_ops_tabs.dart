import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/format.dart';
import 'insights_page.dart' show LockedInsight;

// Pro: weekly and monthly reports, credit sales, worker hours.

const _tabular = [FontFeature.tabularFigures()];

/// The week (Monday to Sunday) or month containing [day].
DayRange periodOf(DateTime day, {required bool monthly}) {
  if (monthly) return DayRange(DateTime(day.year, day.month), DateTime(day.year, day.month + 1));
  final monday = DateTime(day.year, day.month, day.day - (day.weekday - 1));
  return DayRange(monday, DateTime(monday.year, monday.month, monday.day + 7));
}

/// A report and, on plans with worker hours, the hours in the same period.
final _periodProvider = FutureProvider.autoDispose.family<(PeriodReport, HoursReport?), DayRange>((ref, range) async {
  final hours = ref.watch(licenseInfoProvider).has(Feature.staffHours)
      ? ref.watch(shiftsApiProvider).report(range)
      : Future<HoursReport?>.value();
  final report = await ref.watch(periodReportsApiProvider).get(range);
  return (report, await hours);
});

class ReportsTab extends ConsumerStatefulWidget {
  const ReportsTab({super.key});

  @override
  ConsumerState<ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends ConsumerState<ReportsTab> {
  var _monthly = false;
  var _day = DateTime.now();
  var _saving = false;

  DayRange get _range => periodOf(_day, monthly: _monthly);

  void _step(int by) => setState(() {
    _day = _monthly ? DateTime(_day.year, _day.month + by, 1) : _day.add(Duration(days: 7 * by));
  });

  Future<void> _download(PeriodReport r, HoursReport? hours, {required bool pdf}) async {
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final company = await ref.read(receiptHeaderProvider.future).catchError((_) => const ReceiptHeader());
      final bytes = pdf
          ? await periodReportPdf(r, monthly: _monthly, hours: hours, company: company)
          : periodReportCsvBytes(r, monthly: _monthly, hours: hours, company: company);
      final where = await saveFile(periodFileName(r, pdf ? 'pdf' : 'csv'), bytes, pdf ? 'application/pdf' : 'text/csv');
      messenger.showSnackBar(SnackBar(content: Text('Report saved to $where')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Couldn’t save the report: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(licenseInfoProvider).has(Feature.periodReports)) {
      return const LockedInsight(
        feature: Feature.periodReports,
        title: 'Weekly & monthly reports',
        about: 'Sales, profit, payments, credit, best sellers and staff hours for any week or month, to download.',
      );
    }
    final theme = Theme.of(context);
    final range = _range;
    final data = ref.watch(_periodProvider(range));
    final current = !range.to.isBefore(DateTime.now()) && !range.from.isAfter(DateTime.now());
    final last = range.to.subtract(const Duration(days: 1));
    final title = _monthly
        ? '${monthName(range.from.month)} ${range.from.year}'
        : '${shortDate(range.from)} – ${shortDate(last)}';
    return PageBody(
      maxWidth: 1100,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Weekly')),
                ButtonSegment(value: true, label: Text('Monthly')),
              ],
              selected: {_monthly},
              onSelectionChanged: (v) => setState(() => _monthly = v.first),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(tooltip: 'Earlier', onPressed: () => _step(-1), icon: const Icon(Icons.chevron_left)),
                Text(title, style: theme.textTheme.titleMedium),
                IconButton(
                  tooltip: 'Later',
                  onPressed: current ? null : () => _step(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (data.value case (final r, final hours))
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _saving ? null : () => _download(r, hours, pdf: true),
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                    label: const Text('Download PDF'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : () => _download(r, hours, pdf: false),
                    icon: const Icon(Icons.table_view_outlined, size: 18),
                    label: const Text('Excel (CSV)'),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 16),
        switch (data) {
          AsyncData(value: (final r, final hours)) => _ReportBody(report: r, hours: hours),
          AsyncError(:final error) => EmptyState(
            icon: Icons.error_outline,
            title: 'Couldn’t load the report',
            message: error is ApiException ? error.message : '$error',
            action: OutlinedButton(
              onPressed: () => ref.invalidate(_periodProvider(range)),
              child: const Text('Try again'),
            ),
          ),
          _ => const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: CircularProgressIndicator()),
          ),
        },
      ],
    );
  }
}

class _ReportBody extends StatelessWidget {
  const _ReportBody({required this.report, required this.hours});

  final PeriodReport report;
  final HoursReport? hours;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final s = r.summary;
    final best = r.days.isEmpty ? null : r.days.reduce((a, b) => b.totalCents > a.totalCents ? b : a);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatGrid(
          children: [
            StatCard(
              label: 'Sales',
              value: formatCents(s.totalCents),
              icon: Icons.payments_outlined,
              caption: '${s.saleCount} sales',
            ),
            if (s.costCents != null)
              StatCard(
                label: 'Gross profit',
                value: formatCents(s.totalCents - s.costCents!),
                icon: Icons.trending_up,
                caption: s.totalCents == 0
                    ? null
                    : '${((s.totalCents - s.costCents!) * 100 / s.totalCents).toStringAsFixed(0)}% margin',
              ),
            StatCard(
              label: 'Given on credit',
              value: formatCents(r.credit.givenCents),
              icon: Icons.schedule_outlined,
              caption: '${formatCents(r.credit.collectedCents)} collected',
            ),
            StatCard(
              label: 'Owed by customers now',
              value: formatCents(r.credit.outstandingCents),
              icon: Icons.account_balance_wallet_outlined,
              caption: '${r.credit.openSales} sales not paid off',
            ),
          ],
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, c) {
            final days = _Table(
              title: 'Day by day',
              head: const ['Day', 'Sales', 'Total'],
              rows: [
                for (final d in r.days) [weekdayDate(d.day), '${d.saleCount}', formatCents(d.totalCents)],
              ],
              highlight: best == null || best.totalCents == 0 ? null : r.days.indexOf(best),
            );
            final side = Column(
              children: [
                _Table(
                  title: 'Payments',
                  head: const ['Method', 'Sales', 'Amount'],
                  rows: [
                    for (final m in s.byMethod) [paymentLabel(m.method), '${m.count}', formatCents(m.amountCents)],
                  ],
                ),
                const SizedBox(height: 16),
                _Table(
                  title: 'Sales by staff',
                  head: const ['Served by', 'Sales', 'Total'],
                  rows: [
                    for (final g in r.byCashier) [g.name, '${g.saleCount}', formatCents(g.totalCents)],
                  ],
                ),
              ],
            );
            if (c.maxWidth < 840) return Column(children: [days, const SizedBox(height: 16), side]);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: days),
                const SizedBox(width: 16),
                Expanded(child: side),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        _Table(
          title: 'Best sellers',
          head: const ['Product', 'Quantity', 'Revenue'],
          rows: [
            for (final p in r.topProducts) [p.name, formatQty(p.qty), formatCents(p.revenueCents)],
          ],
        ),
        if (hours != null) ...[
          const SizedBox(height: 16),
          _Table(
            title: 'Worker hours',
            head: const ['Worker', 'Shifts', 'Hours'],
            rows: [
              for (final p in hours!.people) [p.name, '${p.shifts}', formatHours(p.seconds)],
            ],
          ),
        ],
      ],
    );
  }
}

/// A titled card with a simple table; numbers right-aligned.
class _Table extends StatelessWidget {
  const _Table({required this.title, required this.head, required this.rows, this.highlight});

  final String title;
  final List<String> head;
  final List<List<String>> rows;
  final int? highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    Widget cells(List<String> values, {TextStyle? style}) => Row(
      children: [
        for (final (i, v) in values.indexed)
          Expanded(
            flex: i == 0 ? 3 : 2,
            child: Text(
              v,
              textAlign: i == 0 ? TextAlign.start : TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: (style ?? theme.textTheme.bodyMedium)?.copyWith(fontFeatures: _tabular),
            ),
          ),
      ],
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.titleSmall),
            const SizedBox(height: 10),
            cells(head, style: muted),
            const Divider(height: 16),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text('Nothing in this period', style: muted),
              ),
            for (final (i, r) in rows.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: cells(
                  r,
                  style: i == highlight
                      ? theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.primary,
                        )
                      : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class CreditTab extends ConsumerWidget {
  const CreditTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(licenseInfoProvider).has(Feature.creditSales)) {
      return const LockedInsight(
        feature: Feature.creditSales,
        title: 'Credit sales',
        about: 'Sell on credit at the till and follow what each customer owes until it is paid off.',
      );
    }
    return const CreditBook();
  }
}

final _hoursProvider = FutureProvider.autoDispose.family<HoursReport, DayRange>(
  (ref, range) => ref.watch(shiftsApiProvider).report(range),
);

class HoursTab extends ConsumerStatefulWidget {
  const HoursTab({super.key});

  @override
  ConsumerState<HoursTab> createState() => _HoursTabState();
}

class _HoursTabState extends ConsumerState<HoursTab> {
  var _period = 0; // 0 this week, 1 last week, 2 this month

  DayRange get _range {
    final now = DateTime.now();
    return switch (_period) {
      1 => periodOf(now.subtract(const Duration(days: 7)), monthly: false),
      2 => periodOf(now, monthly: true),
      _ => periodOf(now, monthly: false),
    };
  }

  Future<void> _end(Shift s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Clock ${s.userName} out?'),
        content: Text(
          'They clocked in at ${formatTime(s.startedAt)} on ${formatDate(s.startedAt)} and haven’t clocked out. '
          'Their shift ends now.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Clock out')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(shiftsApiProvider).end(s.id);
      ref.invalidate(_hoursProvider(_range));
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(licenseInfoProvider).has(Feature.staffHours)) {
      return const LockedInsight(
        feature: Feature.staffHours,
        title: 'Worker hours',
        about: 'Staff clock in and out on the till or in Inventory; see the hours each person worked.',
      );
    }
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final data = ref.watch(_hoursProvider(_range));
    final now = DateTime.now();
    return PageBody(
      maxWidth: 1000,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (i, label) in const [(0, 'This week'), (1, 'Last week'), (2, 'This month')])
              ChoiceChip(
                label: Text(label),
                selected: _period == i,
                showCheckmark: false,
                onSelected: (_) => setState(() => _period = i),
              ),
            const SizedBox(width: 8),
            const ClockButton(),
          ],
        ),
        const SizedBox(height: 16),
        switch (data) {
          AsyncData(:final value) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (value.people.isEmpty)
                const EmptyState(
                  icon: Icons.timer_outlined,
                  title: 'No hours yet',
                  message: 'Staff clock in with the clock button on the till, or here.',
                )
              else
                Card(
                  child: Column(
                    children: [
                      for (final (i, p) in value.people.indexed) ...[
                        if (i > 0) const Divider(),
                        ListTile(
                          leading: CircleAvatar(child: Text(initials(p.name))),
                          title: Text(p.name),
                          subtitle: Text('${p.shifts} ${p.shifts == 1 ? 'shift' : 'shifts'}', style: muted),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (p.onShift) ...[
                                const StatusPill('On shift', tone: PillTone.success),
                                const SizedBox(width: 12),
                              ],
                              Text(
                                formatHours(p.seconds),
                                style: theme.textTheme.titleMedium?.copyWith(fontFeatures: _tabular),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if (value.shifts.isNotEmpty) ...[
                const SizedBox(height: 24),
                const SectionLabel('Shifts'),
                const SizedBox(height: 8),
                Card(
                  child: Column(
                    children: [
                      for (final (i, s) in value.shifts.indexed) ...[
                        if (i > 0) const Divider(),
                        ListTile(
                          dense: true,
                          title: Text(s.userName),
                          subtitle: Text(
                            '${formatDate(s.startedAt)} · ${formatTime(s.startedAt)} – '
                            '${s.open ? 'now' : formatTime(s.endedAt!)}'
                            '${s.endedBy.isEmpty ? '' : ' · clocked out by ${s.endedBy}'}',
                            style: muted,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(formatWorked(s.workedAt(now)), style: const TextStyle(fontFeatures: _tabular)),
                              if (s.open) ...[
                                const SizedBox(width: 8),
                                TextButton(onPressed: () => _end(s), child: const Text('Clock out')),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
          AsyncError(:final error) => EmptyState(
            icon: Icons.error_outline,
            title: 'Couldn’t load the hours',
            message: error is ApiException ? error.message : '$error',
          ),
          _ => const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: CircularProgressIndicator()),
          ),
        },
      ],
    );
  }
}
