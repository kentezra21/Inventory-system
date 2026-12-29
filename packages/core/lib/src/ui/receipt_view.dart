import 'package:flutter/material.dart';

import '../models/product.dart';
import '../models/sale.dart';
import '../money.dart';
import '../quantity.dart';
import '../units.dart';
import 'widgets.dart';

/// Prints a receipt. Completes with null once it printed, or with a message
/// saying what went wrong.
typedef ReceiptPrintAction = Future<String?> Function();

/// Shows a recorded sale as a receipt. [productNames] (optional) lets it name
/// items that are now running low after the sale.
///
/// With [onPrint] the dialog has a Print button. [printing] is a print
/// already under way (the till printing automatically); the dialog shows how
/// it went and offers to try again.
Future<void> showReceiptDialog(
  BuildContext context,
  Sale sale, {
  Map<String, String> productNames = const {},
  String closeLabel = 'Close',
  bool copy = false,
  ReceiptPrintAction? onPrint,
  Future<String?>? printing,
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
            ReceiptView(sale: sale, productNames: productNames, copy: copy),
            const SizedBox(height: 20),
            if (onPrint == null && printing == null)
              FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(closeLabel))
            else
              ReceiptPrintBar(onPrint: onPrint, printing: printing, closeLabel: closeLabel),
          ],
        ),
      ),
    ),
  ),
);

/// Print and close buttons under a receipt, with how the last print went.
class ReceiptPrintBar extends StatefulWidget {
  const ReceiptPrintBar({super.key, this.onPrint, this.printing, this.closeLabel = 'Close'});

  final ReceiptPrintAction? onPrint;
  final Future<String?>? printing;
  final String closeLabel;

  @override
  State<ReceiptPrintBar> createState() => _ReceiptPrintBarState();
}

class _ReceiptPrintBarState extends State<ReceiptPrintBar> {
  var _busy = false;
  var _printed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.printing != null) _track(widget.printing!);
  }

  Future<void> _track(Future<String?> job) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      error = await job;
    } catch (e) {
      error = '$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _printed = _printed || error == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (IconData? icon, String? text, Color? color) = switch (this) {
      _ when _busy => (null, 'Printing…', scheme.onSurfaceVariant),
      _ when _error != null => (Icons.error_outline, _error, scheme.error),
      _ when _printed => (Icons.check_circle_outline, 'Printed', scheme.primary),
      _ => (null, null, null),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: text == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_busy)
                        const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      else
                        Icon(icon, size: 18, color: color),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: color)),
                      ),
                    ],
                  ),
                ),
        ),
        Row(
          children: [
            if (widget.onPrint != null) ...[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : () => _track(widget.onPrint!()),
                  icon: const Icon(Icons.print_outlined, size: 18),
                  label: Text(_error != null ? 'Try again' : (_printed ? 'Print again' : 'Print')),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(widget.closeLabel)),
            ),
          ],
        ),
      ],
    );
  }
}

String _methodLabel(PaymentMethod m) => switch (m) {
  PaymentMethod.cash => 'Cash',
  PaymentMethod.card => 'Card',
  PaymentMethod.mobile => 'Mobile money',
  PaymentMethod.other => 'Other',
  PaymentMethod.credit => 'On credit',
};

/// Unpaid / Partly paid / Paid, for a sale made on credit.
class PaymentStatusPill extends StatelessWidget {
  const PaymentStatusPill(this.status, {super.key});

  final PaymentStatus status;

  @override
  Widget build(BuildContext context) => switch (status) {
    PaymentStatus.unpaid => const StatusPill('Unpaid', tone: PillTone.danger),
    PaymentStatus.partial => const StatusPill('Partly paid', tone: PillTone.warning),
    PaymentStatus.paid => const StatusPill('Paid', tone: PillTone.success),
  };
}

String formatTime(DateTime d) {
  final l = d.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

String formatDate(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final l = d.toLocal();
  return '${l.day} ${months[l.month - 1]} ${l.year}';
}

/// Value-added tax in a sale, per rate. Prices include VAT, so this is the
/// part of the total that is tax, not an amount added on top.
class VatLine {
  const VatLine({required this.rateBp, required this.taxCents, required this.salesCents});

  /// 1600 = 16%.
  final int rateBp;
  final int taxCents;

  /// The sales (VAT included) taxed at this rate.
  final int salesCents;

  String get rateLabel => '${(rateBp / 100).toStringAsFixed(rateBp % 100 == 0 ? 0 : 2)}%';
}

/// Splits a sale's tax by VAT rate. The sale discount is shared out across
/// lines in proportion to their value, as the server does; the largest rate
/// absorbs rounding so the lines add up to the receipt's tax exactly.
List<VatLine> vatBreakdown(Sale sale) {
  final gross = sale.items.fold<int>(0, (a, i) => a + i.lineTotalCents);
  final sales = <int, double>{};
  final tax = <int, double>{};
  for (final i in sale.items) {
    final share = gross == 0 ? 0.0 : sale.discountCents * i.lineTotalCents / gross;
    final net = i.lineTotalCents - share;
    sales[i.taxRateBp] = (sales[i.taxRateBp] ?? 0) + net;
    tax[i.taxRateBp] = (tax[i.taxRateBp] ?? 0) + net * i.taxRateBp / (10000 + i.taxRateBp);
  }
  final lines = [
    for (final rate in sales.keys.toList()..sort((a, b) => b - a))
      VatLine(rateBp: rate, taxCents: tax[rate]!.round(), salesCents: sales[rate]!.round()),
  ];
  final taxed = lines.where((l) => l.rateBp > 0).toList();
  if (taxed.isNotEmpty) {
    final diff = sale.taxCents - taxed.fold<int>(0, (a, l) => a + l.taxCents);
    if (diff != 0) {
      final big = taxed.reduce((a, b) => a.taxCents >= b.taxCents ? a : b);
      lines[lines.indexOf(big)] = VatLine(
        rateBp: big.rateBp,
        taxCents: big.taxCents + diff,
        salesCents: big.salesCents,
      );
    }
  }
  return lines;
}

class ReceiptView extends StatelessWidget {
  const ReceiptView({super.key, required this.sale, this.productNames = const {}, this.copy = false});

  final Sale sale;
  final Map<String, String> productNames;

  /// A reprint or archive copy: marked as such and without the change due.
  final bool copy;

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
        if (copy)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              border: Border.all(color: scheme.outline),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              'COPY',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge?.copyWith(letterSpacing: 4, fontWeight: FontWeight.w700),
            ),
          ),
        if (sale.changeCents != null && !copy)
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
              const StatusPill('Check stock', tone: PillTone.warning)
            else if (sale.onCredit)
              PaymentStatusPill(sale.paymentStatus),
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
        if (sale.customerName.isNotEmpty || sale.customerPhone.isNotEmpty)
          Text(
            'Customer: ${[sale.customerName, sale.customerPhone].where((s) => s.isNotEmpty).join(' · ')}',
            style: muted,
          ),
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
                      Text('${formatQtyIn(i.qty, i.unit)} × ${formatCents(i.unitPriceCents)}', style: muted),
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
        for (final v in vatBreakdown(sale))
          v.rateBp == 0
              ? row('VAT exempt items', formatCents(v.salesCents), style: muted)
              : row('VAT ${v.rateLabel} included', formatCents(v.taxCents), style: muted),
        const SizedBox(height: 8),
        for (final p in sale.payments)
          row(
            p.reference.isEmpty ? _methodLabel(p.method) : '${_methodLabel(p.method)} · ${p.reference}',
            formatCents(p.amountCents),
            style: muted,
          ),
        if (sale.onCredit) ...[
          for (final c in sale.creditPayments)
            row(
              'Paid ${formatDate(c.createdAt)} · ${_methodLabel(c.method)}'
              '${c.receivedBy.isEmpty ? '' : ' · ${c.receivedBy}'}',
              formatCents(c.amountCents),
              style: muted,
            ),
          row(
            sale.balanceCents > 0 ? 'Balance due' : 'Paid in full',
            formatCents(sale.balanceCents),
            style: theme.textTheme.titleSmall?.copyWith(color: sale.balanceCents > 0 ? scheme.error : null),
          ),
        ],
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
