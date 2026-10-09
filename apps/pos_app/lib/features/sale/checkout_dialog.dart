import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/sync.dart';
import 'cart.dart';

enum _DiscountMode { none, percent, amount }

/// Takes payment for the cart and saves the sale on the till, then uploads it
/// if the server can be reached. Returns the sale as recorded by the server,
/// or a pending local copy ([Sale.isPending]) when it is still waiting to
/// upload; null if the cashier backs out.
Future<Sale?> showCheckoutDialog(BuildContext context, List<CartLine> lines) => showDialog<Sale>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _CheckoutDialog(lines: lines),
);

class _CheckoutDialog extends ConsumerStatefulWidget {
  const _CheckoutDialog({required this.lines});

  final List<CartLine> lines;

  @override
  ConsumerState<_CheckoutDialog> createState() => _CheckoutDialogState();
}

class _CheckoutDialogState extends ConsumerState<_CheckoutDialog> {
  // One id per checkout: retrying after a network error can't sell twice.
  final _clientSaleId = const Uuid().v4();
  final _discount = TextEditingController();
  final _cash = TextEditingController();
  final _reference = TextEditingController();
  final _customerPhone = TextEditingController();
  final _customerName = TextEditingController();
  var _addCustomer = false;

  /// On credit: what the customer pays now in cash; the rest is owed.
  final _deposit = TextEditingController();
  var _mode = _DiscountMode.none;
  var _method = PaymentMethod.cash;
  bool _busy = false;
  String? _error;

  int get _gross => cartTotalCents(widget.lines);

  @override
  void initState() {
    super.initState();
    for (final c in [_discount, _cash, _reference]) {
      c.addListener(() => setState(() => _error = null));
    }
  }

  @override
  void dispose() {
    _discount.dispose();
    _cash.dispose();
    _reference.dispose();
    _customerPhone.dispose();
    _customerName.dispose();
    _deposit.dispose();
    super.dispose();
  }

  bool get _credit => _method == PaymentMethod.credit;

  /// On credit: paid now (cash), or null when the entry is invalid.
  int? get _depositCents => _deposit.text.trim().isEmpty ? 0 : parseCents(_deposit.text);

  /// Discount in cents, or null when the entry is invalid.
  int? get _discountCents {
    final raw = _discount.text.trim();
    if (_mode == _DiscountMode.none || raw.isEmpty) return 0;
    if (_mode == _DiscountMode.percent) {
      final pct = double.tryParse(raw);
      if (pct == null || pct < 0 || pct > 100) return null;
      return (_gross * pct / 100).round();
    }
    final cents = parseCents(raw);
    return cents == null || cents > _gross ? null : cents;
  }

  int get _total => _gross - (_discountCents ?? 0);

  /// Cash handed over; defaults to the exact total when left blank.
  int? get _tendered => _cash.text.trim().isEmpty ? _total : parseCents(_cash.text);

  String? get _problem {
    if (_discountCents == null) {
      return _mode == _DiscountMode.percent ? 'Enter a percentage from 0 to 100' : 'The discount can’t exceed the sale';
    }
    if (_method == PaymentMethod.cash) {
      final t = _tendered;
      if (t == null) return 'Enter the cash received, e.g. 500';
      if (t < _total) return 'Cash received is less than the total';
    }
    if (_credit) {
      final d = _depositCents;
      if (d == null) return 'Enter what the customer pays now, e.g. 200, or leave it empty';
      if (d >= _total) return 'That pays the whole sale; choose Cash instead';
      if (_customerName.text.trim().isEmpty || _customerPhone.text.trim().isEmpty) {
        return 'A sale on credit needs the customer’s name and phone number';
      }
    }
    return null;
  }

  Future<void> _complete() async {
    final problem = _problem;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final user = ref.read(authControllerProvider).value?.user;
    if (user == null) return;
    final discount = _discountCents!;
    final draft = SaleDraft(
      clientSaleId: _clientSaleId,
      discountCents: discount,
      createdAt: DateTime.now(),
      cashierId: user.id,
      customerPhone: _addCustomer || _credit ? _customerPhone.text.trim() : '',
      customerName: (_addCustomer || _credit) && _customerPhone.text.trim().isNotEmpty
          ? _customerName.text.trim()
          : '',
      items: [for (final l in widget.lines) SaleLineDraft.snapshot(l.product, l.qty.toDouble())],
      payments: [
        if (_credit) ...[
          // Paid now in cash, and the rest owed.
          if (_depositCents! > 0) Payment(method: PaymentMethod.cash, amountCents: _depositCents!),
          if (_total > 0) Payment(method: PaymentMethod.credit, amountCents: _total - _depositCents!),
        ] else if (_total > 0)
          Payment(
            method: _method,
            amountCents: _method == PaymentMethod.cash ? _tendered! : _total,
            reference: _reference.text.trim(),
          ),
      ],
    );
    final totals = SaleTotals.of(widget.lines, discountCents: discount);
    try {
      await ref.read(localDbProvider).enqueueSale(draft, cashierId: user.id, totalCents: totals.totalCents);
    } catch (e) {
      if (mounted) setState(() => _error = 'Couldn’t save the sale on this till: $e');
      if (mounted) setState(() => _busy = false);
      return;
    }
    // The sale is safe now. Upload it if we can; otherwise it waits.
    final result = await ref.read(syncProvider.notifier).uploadNow(_clientSaleId);
    final tendered = draft.payments.fold(0, (sum, p) => sum + p.amountCents);
    final change = (tendered - totals.totalCents).clamp(0, double.maxFinite).toInt();
    final recorded = result?.recorded == true ? result!.sale : null;
    final sale = recorded != null
        ? _withChange(recorded, change)
        : _pendingSale(draft, user, totals, change, problem: result?.error);
    if (mounted) Navigator.of(context).pop(sale);
  }

  // A duplicate (already recorded) comes back without the change due.
  Sale _withChange(Sale s, int change) => s.changeCents != null ? s : _copy(s, changeCents: change);

  /// The sale as the till recorded it, shown until the server has it.
  Sale _pendingSale(SaleDraft draft, User user, SaleTotals totals, int change, {String? problem}) => Sale(
    id: '',
    clientSaleId: draft.clientSaleId,
    receiptNo: 0,
    locationId: '',
    cashierId: user.id,
    cashierName: user.name,
    subtotalCents: totals.totalCents - totals.taxCents,
    taxCents: totals.taxCents,
    discountCents: draft.discountCents,
    totalCents: totals.totalCents,
    status: Sale.pendingStatus,
    needsReview: problem != null,
    createdAt: draft.createdAt!,
    itemCount: widget.lines.fold(0, (sum, l) => sum + l.qty),
    items: [
      for (final l in widget.lines)
        SaleItem(
          productId: l.product.id,
          name: l.product.name,
          qty: l.qty.toDouble(),
          unitPriceCents: l.product.priceCents,
          taxRateBp: l.product.taxRateBp,
          lineTotalCents: l.lineTotalCents,
        ),
    ],
    payments: [
      for (final p in draft.payments)
        Payment(
          method: p.method,
          amountCents: p.method == PaymentMethod.cash ? p.amountCents - change : p.amountCents,
          reference: p.reference,
        ),
    ],
    changeCents: change,
    customerName: draft.customerName,
    customerPhone: draft.customerPhone,
    creditCents: _owed(draft),
    balanceCents: _owed(draft),
    paymentStatus: _owed(draft) == 0
        ? PaymentStatus.paid
        : (_owed(draft) >= totals.totalCents ? PaymentStatus.unpaid : PaymentStatus.partial),
    stockAfter: [
      for (final l in widget.lines)
        if (l.product.trackStock)
          StockAfterSale(
            productId: l.product.id,
            qty: l.product.stockQty - l.qty,
            reorderLevel: l.product.reorderLevel,
          ),
    ],
  );

  int _owed(SaleDraft d) =>
      d.payments.where((p) => p.method == PaymentMethod.credit).fold(0, (sum, p) => sum + p.amountCents);

  Sale _copy(Sale s, {int? changeCents}) => Sale(
    id: s.id,
    clientSaleId: s.clientSaleId,
    receiptNo: s.receiptNo,
    locationId: s.locationId,
    cashierId: s.cashierId,
    cashierName: s.cashierName,
    subtotalCents: s.subtotalCents,
    taxCents: s.taxCents,
    discountCents: s.discountCents,
    totalCents: s.totalCents,
    status: s.status,
    needsReview: s.needsReview,
    createdAt: s.createdAt,
    itemCount: s.itemCount,
    items: s.items,
    payments: s.payments,
    changeCents: changeCents ?? s.changeCents,
    duplicate: s.duplicate,
    stockAfter: s.stockAfter,
    customerName: s.customerName,
    customerPhone: s.customerPhone,
    creditCents: s.creditCents,
    repaidCents: s.repaidCents,
    balanceCents: s.balanceCents,
    paymentStatus: s.paymentStatus,
    creditPayments: s.creditPayments,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final discount = _discountCents;
    final tendered = _tendered;
    final change = _method == PaymentMethod.cash && tendered != null ? tendered - _total : null;
    final error = _error;
    final narrow = MediaQuery.sizeOf(context).width < 480;
    const tabular = [FontFeature.tabularFigures()];

    Widget row(String label, String value, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: muted)),
          Text(value, style: (style ?? theme.textTheme.bodyMedium)?.copyWith(fontFeatures: tabular)),
        ],
      ),
    );

    // Quick cash amounts: exact, then the next round notes above the total.
    final quick = <int>{
      _total,
      for (final step in [5000, 10000, 50000, 100000]) ((_total + step - 1) ~/ step) * step,
    }.where((c) => c >= _total && c > 0).take(4).toList();

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Checkout', style: theme.textTheme.titleLarge),
              Text('${cartItemCount(widget.lines)} items', style: muted),
              const SizedBox(height: 20),
              const SectionLabel('Discount'),
              const SizedBox(height: 8),
              SegmentedButton<_DiscountMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: _DiscountMode.none, label: Text('None')),
                  ButtonSegment(value: _DiscountMode.percent, label: Text('Percent')),
                  ButtonSegment(value: _DiscountMode.amount, label: Text('Amount')),
                ],
                selected: {_mode},
                onSelectionChanged: (s) => setState(() {
                  _mode = s.first;
                  _discount.clear();
                }),
              ),
              if (_mode != _DiscountMode.none) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _discount,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: _mode == _DiscountMode.percent ? 'Discount %' : 'Discount amount',
                    suffixText: _mode == _DiscountMode.percent ? '%' : null,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(10)),
                child: Column(
                  children: [
                    row('Subtotal', formatCents(_gross)),
                    if ((discount ?? 0) > 0) row('Discount', '−${formatCents(discount!)}'),
                    const Divider(height: 20),
                    row(
                      'Total',
                      formatCents(_total),
                      style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              const SectionLabel('Payment'),
              const SizedBox(height: 8),
              SegmentedButton<PaymentMethod>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: PaymentMethod.cash,
                    label: const Text('Cash'),
                    icon: narrow ? null : const Icon(Icons.payments_outlined),
                  ),
                  ButtonSegment(
                    value: PaymentMethod.card,
                    label: const Text('Card'),
                    icon: narrow ? null : const Icon(Icons.credit_card),
                  ),
                  ButtonSegment(
                    value: PaymentMethod.mobile,
                    label: const Text('Mobile'),
                    icon: narrow ? null : const Icon(Icons.phone_iphone),
                  ),
                  // Pro: the customer pays later.
                  if (ref.watch(licenseInfoProvider).has(Feature.creditSales))
                    ButtonSegment(
                      value: PaymentMethod.credit,
                      label: const Text('Credit'),
                      icon: narrow ? null : const Icon(Icons.schedule_outlined),
                    ),
                ],
                selected: {_method},
                onSelectionChanged: (s) => setState(() {
                  _method = s.first;
                  _error = null;
                }),
              ),
              const SizedBox(height: 12),
              if (_method == PaymentMethod.cash) ...[
                TextField(
                  controller: _cash,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onSubmitted: (_) => _complete(),
                  decoration: InputDecoration(labelText: 'Cash received', hintText: formatCents(_total)),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in quick)
                      ActionChip(
                        label: Text(c == _total ? 'Exact' : formatCents(c)),
                        onPressed: () => _cash.text = formatCents(c).replaceAll(',', ''),
                      ),
                  ],
                ),
                if (change != null && change > 0) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(10)),
                    child: Row(
                      children: [
                        Text('Change due', style: TextStyle(color: scheme.onPrimaryContainer)),
                        const Spacer(),
                        Text(
                          formatCents(change),
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: scheme.onPrimaryContainer,
                            fontFeatures: tabular,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ] else if (_credit) ...[
                TextField(
                  controller: _deposit,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Paid now in cash (optional)',
                    hintText: '0',
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(10)),
                  child: Row(
                    children: [
                      Text('Owed on credit', style: TextStyle(color: scheme.onErrorContainer)),
                      const Spacer(),
                      Text(
                        formatCents((_total - (_depositCents ?? 0)).clamp(0, _total)),
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: scheme.onErrorContainer,
                          fontFeatures: tabular,
                        ),
                      ),
                    ],
                  ),
                ),
              ] else
                TextField(
                  controller: _reference,
                  onSubmitted: (_) => _complete(),
                  decoration: InputDecoration(
                    labelText: _method == PaymentMethod.mobile
                        ? 'Transaction code (optional)'
                        : 'Card reference (optional)',
                  ),
                ),
              const SizedBox(height: 12),
              // An optional customer: for customer reports and finding their receipts later.
              // On credit the customer is needed: they owe the money.
              if (!_addCustomer && !_credit)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _addCustomer = true),
                    icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                    label: const Text('Add customer (optional)'),
                  ),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customerPhone,
                        autofocus: true,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(labelText: 'Customer phone'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _customerName,
                        textCapitalization: TextCapitalization.words,
                        decoration: InputDecoration(labelText: _credit ? 'Customer name' : 'Name (optional)'),
                      ),
                    ),
                  ],
                ),
              if (error != null) ...[const SizedBox(height: 12), Text(error, style: TextStyle(color: scheme.error))],
              const SizedBox(height: 24),
              Row(
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Back to cart'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _complete,
                        icon: _busy
                            ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.check),
                        label: Text('Complete · ${formatCents(_total)}', overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
