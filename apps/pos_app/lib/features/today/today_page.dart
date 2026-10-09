import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/sync.dart';
import '../../printing/print_job.dart';
import '../../printing/receipt_printer.dart';

/// Sales summary for one day (this cashier's, or everyone's for managers).
final daySummaryProvider = FutureProvider.autoDispose.family<SalesSummary, DayRange>(
  (ref, range) => ref.watch(salesApiProvider).summary(range),
);

final daySalesProvider = FutureProvider.autoDispose.family<List<Sale>, DayRange>(
  (ref, range) => ref.watch(salesApiProvider).list(range, limit: 200),
);

/// End-of-day view: totals, takings by payment method and every sale.
class TodayPage extends ConsumerStatefulWidget {
  const TodayPage({super.key});

  @override
  ConsumerState<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends ConsumerState<TodayPage> {
  var _day = DayRange.today();

  bool get _isToday => _day == DayRange.today();

  void _shift(int days) => setState(() {
    final from = DateTime(_day.from.year, _day.from.month, _day.from.day + days);
    _day = DayRange(from, DateTime(from.year, from.month, from.day + 1));
  });

  Future<void> _open(Sale header) async {
    try {
      final api = ref.read(salesApiProvider);
      final printer = ref.read(receiptPrinterProvider);
      final sale = await api.get(header.id);
      final settings = await printer.settings();
      // Printing from here is a reprint: marked COPY and logged.
      final job = ReceiptPrintJob(printer, api, sale, printed: true);
      if (mounted) await showReceiptDialog(context, sale, onPrint: settings.isSet ? job.print : null);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = ref.watch(daySummaryProvider(_day));
    final sales = ref.watch(daySalesProvider(_day));
    final allStaff = ref.watch(authControllerProvider).value?.user.role.canViewDashboard ?? false;
    // Refresh once waiting sales have uploaded.
    ref.listen(outboxProvider, (prev, next) {
      if ((next.value?.length ?? 0) < (prev?.value?.length ?? 0)) {
        ref.invalidate(daySummaryProvider(_day));
        ref.invalidate(daySalesProvider(_day));
      }
    });
    // Sales on this till the server doesn't have yet aren't in its totals.
    final unsent = (ref.watch(outboxProvider).value ?? const [])
        .where((s) => !s.createdAt.isBefore(_day.from) && s.createdAt.isBefore(_day.to))
        .toList();

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back to the till',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
        title: const Text('End of day'),
        bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(daySummaryProvider(_day));
          ref.invalidate(daySalesProvider(_day));
        },
        child: PageBody(
          maxWidth: 900,
          children: [
            Row(
              children: [
                IconButton(tooltip: 'Previous day', icon: const Icon(Icons.chevron_left), onPressed: () => _shift(-1)),
                Expanded(
                  child: Column(
                    children: [
                      Text(_isToday ? 'Today' : formatDate(_day.from), style: theme.textTheme.titleLarge),
                      Text(
                        allStaff ? 'All tills' : 'Your sales',
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Next day',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _isToday ? null : () => _shift(1),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (unsent.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(Icons.cloud_upload_outlined, color: theme.colorScheme.onSurfaceVariant),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '${unsent.length == 1 ? '1 sale' : '${unsent.length} sales'} '
                        '(${formatCents(unsent.fold(0, (sum, s) => sum + s.totalCents))}) saved on this till '
                        'haven’t uploaded yet, so they’re not in these totals.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            switch (summary) {
              AsyncData(:final value) => _Summary(summary: value),
              AsyncError(:final error) => Card(
                child: EmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Couldn’t load the day',
                  message: error is ApiException ? error.message : '$error',
                ),
              ),
              _ => const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
            },
            const SizedBox(height: 24),
            const SectionLabel('Sales'),
            const SizedBox(height: 8),
            Card(
              clipBehavior: Clip.antiAlias,
              child: switch (sales) {
                AsyncData(:final value) when value.isEmpty => const EmptyState(
                  icon: Icons.receipt_long_outlined,
                  title: 'No sales yet',
                ),
                AsyncData(:final value) => Column(
                  children: [
                    for (final (i, s) in value.indexed) ...[
                      if (i > 0) const Divider(),
                      ListTile(
                        shape: const RoundedRectangleBorder(),
                        onTap: () => _open(s),
                        title: Text('#${s.receiptNo} · ${formatTime(s.createdAt)}'),
                        subtitle: Text(
                          [
                            '${formatQty(s.itemCount)} items',
                            if (allStaff) s.cashierName,
                            if (s.discountCents > 0) 'discount ${formatCents(s.discountCents)}',
                          ].join(' · '),
                        ),
                        trailing: Text(
                          formatCents(s.totalCents),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                AsyncError(:final error) => EmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Couldn’t load sales',
                  message: error is ApiException ? error.message : '$error',
                ),
                _ => const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.summary});

  final SalesSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = summary;
    String label(PaymentMethod m) => switch (m) {
      PaymentMethod.cash => 'Cash',
      PaymentMethod.card => 'Card',
      PaymentMethod.mobile => 'Mobile money',
      PaymentMethod.other => 'Other',
      PaymentMethod.credit => 'On credit',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatGrid(
          children: [
            StatCard(
              label: 'Total sales',
              value: formatCents(s.totalCents),
              icon: Icons.payments_outlined,
              caption: 'Includes ${formatCents(s.taxCents)} tax',
            ),
            StatCard(
              label: 'Sales',
              value: '${s.saleCount}',
              icon: Icons.receipt_long_outlined,
              caption: s.saleCount == 0 ? 'No sales yet' : 'Avg ${formatCents(s.totalCents ~/ s.saleCount)}',
            ),
            StatCard(
              label: 'Items sold',
              value: formatQty(s.itemCount),
              icon: Icons.shopping_basket_outlined,
              caption: 'Units across all sales',
            ),
            StatCard(
              label: 'Discounts',
              value: formatCents(s.discountCents),
              icon: Icons.local_offer_outlined,
              caption: 'From ${formatCents(s.grossCents)} before discounts',
            ),
          ],
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Takings by payment', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                if (s.byMethod.isEmpty)
                  Text(
                    'Nothing taken yet.',
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                for (final m in s.byMethod)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(child: Text('${label(m.method)} · ${m.count} ${m.count == 1 ? 'sale' : 'sales'}')),
                        Text(
                          formatCents(m.amountCents),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
