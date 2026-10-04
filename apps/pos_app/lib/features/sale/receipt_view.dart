import 'package:core/core.dart';
import 'package:flutter/material.dart';

/// Shows a recorded sale as a receipt. [products] (optional) lets it name
/// items that are now running low after the sale.
Future<void> showReceiptDialog(
  BuildContext context,
  Sale sale, {
  Map<String, String> productNames = const {},
  String closeLabel = 'Close',
}) => showDialog<void>(
  context: context,
  builder: (context) => Dialog(
    insetPadding: const EdgeInsets.all(16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ReceiptView(sale: sale, productNames: productNames),
            const SizedBox(height: 20),
            FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(closeLabel)),
          ],
        ),
      ),
    ),
  ),
);

String _methodLabel(PaymentMethod m) => switch (m) {
  PaymentMethod.cash => 'Cash',
  PaymentMethod.card => 'Card',
  PaymentMethod.mobile => 'Mobile money',
  PaymentMethod.other => 'Other',
};

String formatTime(DateTime d) {
  final l = d.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

String formatDate(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final l = d.toLocal();
  return '${l.day} ${months[l.month - 1]} ${l.year}';
}

class ReceiptView extends StatelessWidget {
  const ReceiptView({super.key, required this.sale, this.productNames = const {}});

  final Sale sale;
  final Map<String, String> productNames;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    const tabular = [FontFeature.tabularFigures()];
    Widget row(String label, String value, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style ?? theme.textTheme.bodyMedium)),
          Text(value, style: (style ?? theme.textTheme.bodyMedium)?.copyWith(fontFeatures: tabular)),
        ],
      ),
    );
    final low = [
      for (final s in sale.stockAfter)
        if (stockStatusOf(s.qty, s.reorderLevel) != StockStatus.inStock) s,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sale.changeCents != null)
          Container(
            margin: const EdgeInsets.only(bottom: 20),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(12)),
            child: Column(
              children: [
                Icon(Icons.check_circle, color: scheme.onPrimaryContainer, size: 32),
                const SizedBox(height: 6),
                Text('Sale complete', style: theme.textTheme.titleMedium?.copyWith(color: scheme.onPrimaryContainer)),
                if (sale.changeCents! > 0) ...[
                  const SizedBox(height: 8),
                  Text('Change due', style: TextStyle(color: scheme.onPrimaryContainer)),
                  Text(
                    formatCents(sale.changeCents!),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w700,
                      fontFeatures: tabular,
                    ),
                  ),
                ],
              ],
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                sale.isPending ? 'Receipt (not uploaded yet)' : 'Receipt #${sale.receiptNo}',
                style: theme.textTheme.titleMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (sale.isPending)
              const StatusPill('Saved on till', tone: PillTone.warning)
            else if (sale.needsReview)
              const StatusPill('Check stock', tone: PillTone.warning),
          ],
        ),
        if (sale.isPending)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Text(
              sale.needsReview
                  ? 'The server refused this sale. It is kept on this till; ask a manager to check.'
                  : 'The sale is complete. It uploads and gets a receipt number when the till is back online.',
              style: muted,
            ),
          ),
        Text('${formatDate(sale.createdAt)}, ${formatTime(sale.createdAt)} · ${sale.cashierName}', style: muted),
        const SizedBox(height: 12),
        const Divider(),
        const SizedBox(height: 8),
        for (final i in sale.items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(i.name, style: theme.textTheme.bodyMedium),
                      Text('${formatQty(i.qty)} × ${formatCents(i.unitPriceCents)}', style: muted),
                    ],
                  ),
                ),
                Text(formatCents(i.lineTotalCents), style: theme.textTheme.bodyMedium?.copyWith(fontFeatures: tabular)),
              ],
            ),
          ),
        const SizedBox(height: 8),
        const Divider(),
        const SizedBox(height: 8),
        if (sale.discountCents > 0) ...[
          row('Subtotal', formatCents(sale.grossCents)),
          row('Discount', '−${formatCents(sale.discountCents)}'),
        ],
        row('Total', formatCents(sale.totalCents), style: theme.textTheme.titleMedium),
        row('Includes tax', formatCents(sale.taxCents), style: muted),
        const SizedBox(height: 8),
        for (final p in sale.payments)
          row(
            p.reference.isEmpty ? _methodLabel(p.method) : '${_methodLabel(p.method)} · ${p.reference}',
            formatCents(p.amountCents),
            style: muted,
          ),
        if (low.isNotEmpty) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(10)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionLabel('Running low'),
                const SizedBox(height: 6),
                for (final s in low)
                  Text(
                    '${productNames[s.productId] ?? 'An item'}: ${s.qty <= 0 ? 'out of stock' : '${formatQty(s.qty)} left'}',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
