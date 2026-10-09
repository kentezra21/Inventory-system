import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_exception.dart';
import '../api/pro_ops_api.dart';
import '../auth/providers.dart';
import '../models/sale.dart';
import '../money.dart';
import 'receipt_view.dart';
import 'widgets.dart';

/// Sales made on credit and what customers still owe. At the till a cashier
/// records what a customer pays off; a manager sees the whole book.
class CreditBook extends ConsumerStatefulWidget {
  const CreditBook({super.key, this.onPrint});

  /// Prints a receipt (the POS passes its printer); null hides printing.
  final Future<void> Function(Sale sale)? onPrint;

  @override
  ConsumerState<CreditBook> createState() => _CreditBookState();
}

class _CreditBookState extends ConsumerState<CreditBook> {
  var _filter = CreditFilter.open;
  final _search = TextEditingController();
  Timer? _debounce;
  late Future<CreditList> _list = _load();

  Future<CreditList> _load() => ref.read(creditApiProvider).list(filter: _filter, q: _search.text.trim());

  void _reload() => setState(() => _list = _load());

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _open(Sale s) async {
    final changed = await showCreditSale(context, s.id, onPrint: widget.onPrint);
    if (changed && mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    const tabular = [FontFeature.tabularFigures()];
    return FutureBuilder<CreditList>(
      future: _list,
      builder: (context, snap) {
        final data = snap.data;
        return RefreshIndicator(
          onRefresh: () async => _reload(),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (data != null)
                        StatGrid(
                          children: [
                            StatCard(
                              label: 'Owed by customers',
                              value: formatCents(data.totals.outstandingCents),
                              icon: Icons.account_balance_wallet_outlined,
                            ),
                            StatCard(
                              label: 'Sales not paid off',
                              value: '${data.totals.openSales}',
                              icon: Icons.receipt_long_outlined,
                            ),
                            StatCard(
                              label: 'Customers owing',
                              value: '${data.totals.customers}',
                              icon: Icons.people_outline,
                            ),
                          ],
                        ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final (f, label) in const [
                            (CreditFilter.open, 'Owing'),
                            (CreditFilter.unpaid, 'Unpaid'),
                            (CreditFilter.partial, 'Partly paid'),
                            (CreditFilter.paid, 'Paid'),
                            (CreditFilter.all, 'All'),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: _filter == f,
                              showCheckmark: false,
                              onSelected: (_) {
                                _filter = f;
                                _reload();
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _search,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Customer name, phone or receipt number',
                        ),
                        onChanged: (_) {
                          _debounce?.cancel();
                          _debounce = Timer(const Duration(milliseconds: 350), _reload);
                        },
                      ),
                      const SizedBox(height: 12),
                      if (snap.hasError)
                        EmptyState(
                          icon: Icons.error_outline,
                          title: 'Couldn’t load credit sales',
                          message: snap.error is ApiException ? (snap.error as ApiException).message : '${snap.error}',
                          action: OutlinedButton(onPressed: _reload, child: const Text('Try again')),
                        )
                      else if (data == null)
                        const Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else if (data.items.isEmpty)
                        EmptyState(
                          icon: Icons.task_alt,
                          title: _filter == CreditFilter.open ? 'Nobody owes anything' : 'No credit sales here',
                          message: 'Sell on credit by choosing Credit at checkout, with the customer’s name and phone.',
                        )
                      else
                        Card(
                          child: Column(
                            children: [
                              for (final (i, s) in data.items.indexed) ...[
                                if (i > 0) const Divider(),
                                ListTile(
                                  onTap: () => _open(s),
                                  title: Text(
                                    s.customerName.isEmpty ? s.customerPhone : s.customerName,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    '${s.customerPhone} · #${s.receiptNo} · ${formatDate(s.createdAt)}',
                                    style: muted,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        s.balanceCents > 0 ? formatCents(s.balanceCents) : formatCents(s.totalCents),
                                        style: theme.textTheme.titleSmall?.copyWith(fontFeatures: tabular),
                                      ),
                                      const SizedBox(height: 2),
                                      PaymentStatusPill(s.paymentStatus),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// One credit sale: its receipt, what's been paid off and what's owed, and
/// "Record payment". Returns whether a payment was recorded.
Future<bool> showCreditSale(BuildContext context, String saleId, {Future<void> Function(Sale sale)? onPrint}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _CreditSaleDialog(saleId: saleId, onPrint: onPrint),
    ) ??
    false;

class _CreditSaleDialog extends ConsumerStatefulWidget {
  const _CreditSaleDialog({required this.saleId, this.onPrint});

  final String saleId;
  final Future<void> Function(Sale sale)? onPrint;

  @override
  ConsumerState<_CreditSaleDialog> createState() => _CreditSaleDialogState();
}

class _CreditSaleDialogState extends ConsumerState<_CreditSaleDialog> {
  late Future<Sale> _sale = ref.read(salesApiProvider).get(widget.saleId);
  var _paid = false;

  Future<void> _pay(Sale s) async {
    final updated = await showDialog<Sale>(
      context: context,
      builder: (_) => _PayDialog(sale: s),
    );
    if (updated == null || !mounted) return;
    setState(() {
      _paid = true;
      _sale = Future.value(updated);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: FutureBuilder<Sale>(
          future: _sale,
          builder: (context, snap) {
            final s = snap.data;
            if (snap.hasError) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Text(snap.error is ApiException ? (snap.error as ApiException).message : '${snap.error}'),
              );
            }
            if (s == null) {
              return const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            return SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ReceiptView(sale: s, copy: true),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    children: [
                      if (widget.onPrint != null)
                        OutlinedButton.icon(
                          onPressed: () => widget.onPrint!(s),
                          icon: const Icon(Icons.print_outlined, size: 18),
                          label: const Text('Print'),
                        ),
                      TextButton(onPressed: () => Navigator.pop(context, _paid), child: const Text('Close')),
                      if (s.balanceCents > 0)
                        FilledButton.icon(
                          onPressed: () => _pay(s),
                          icon: const Icon(Icons.payments_outlined, size: 18),
                          label: const Text('Record payment'),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// What the customer pays now, and how. Returns the updated sale.
class _PayDialog extends ConsumerStatefulWidget {
  const _PayDialog({required this.sale});

  final Sale sale;

  @override
  ConsumerState<_PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends ConsumerState<_PayDialog> {
  late final _amount = TextEditingController(text: formatCents(widget.sale.balanceCents).replaceAll(',', ''));
  final _reference = TextEditingController();
  var _method = PaymentMethod.cash;
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final cents = parseCents(_amount.text);
    if (cents == null || cents <= 0) {
      setState(() => _error = 'Enter the amount paid, e.g. 500');
      return;
    }
    if (cents > widget.sale.balanceCents) {
      setState(() => _error = 'That’s more than is owed (${formatCents(widget.sale.balanceCents)})');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await ref
          .read(creditApiProvider)
          .pay(widget.sale.id, method: _method, amountCents: cents, reference: _reference.text.trim());
      if (mounted) Navigator.pop(context, s);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.sale;
    return AlertDialog(
      title: const Text('Record payment'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${s.customerName.isEmpty ? s.customerPhone : s.customerName} owes '
              '${formatCents(s.balanceCents)} on receipt #${s.receiptNo}.',
            ),
            const SizedBox(height: 16),
            SegmentedButton<PaymentMethod>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: PaymentMethod.cash, label: Text('Cash')),
                ButtonSegment(value: PaymentMethod.mobile, label: Text('Mobile')),
                ButtonSegment(value: PaymentMethod.card, label: Text('Card')),
              ],
              selected: {_method},
              onSelectionChanged: (v) => setState(() => _method = v.first),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount paid'),
              onSubmitted: (_) => _save(),
            ),
            if (_method != PaymentMethod.cash) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _reference,
                decoration: InputDecoration(
                  labelText: _method == PaymentMethod.mobile ? 'Transaction code (optional)' : 'Reference (optional)',
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _save, child: const Text('Save payment')),
      ],
    );
  }
}
