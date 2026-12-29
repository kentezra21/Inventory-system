import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/sync.dart';
import '../../printing/print_job.dart';
import '../../printing/receipt_printer.dart';
import '../sync/sync_indicator.dart';
import '../today/today_page.dart';
import 'amount_dialog.dart';
import 'cart.dart';
import 'catalog.dart';
import 'checkout_dialog.dart';

/// The till: scan or tap items into the cart. On wide screens the product
/// grid and the order sit side by side; on phones the order fills the screen
/// and products open in a sheet. The scan box also takes product names: a
/// single match is added, several open the product search. Everything here
/// reads the till's local catalog, so selling carries on offline.
class SalePage extends ConsumerStatefulWidget {
  const SalePage({super.key});

  @override
  ConsumerState<SalePage> createState() => _SalePageState();
}

class _SalePageState extends ConsumerState<SalePage> {
  int _pending = 0;
  String? _lastAddedId;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _onBarcode(String code) async {
    setState(() => _pending++);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final product =
          await ref.read(localDbProvider).byBarcode(code) ??
          // Maybe added since the last sync.
          await ref.read(syncProvider.notifier).lookUpOnline(code);
      if (!mounted) return;
      if (product == null) {
        // Not a barcode: treat it as the start of a name, e.g. "mil".
        if (RegExp(r'[A-Za-z]').hasMatch(code)) {
          await _searchByName(code);
        } else {
          final offline = !ref.read(syncProvider).online;
          _notify(messenger, offline ? 'Unknown barcode $code (offline)' : 'Unknown barcode $code', error: true);
        }
      } else if (!product.active) {
        _notify(messenger, '${product.name} is not for sale', error: true);
      } else {
        _add(product);
      }
    } finally {
      if (mounted) setState(() => _pending--);
    }
  }

  /// Adds the only product matching [text], or shows the matches to pick from.
  Future<void> _searchByName(String text) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _pending++);
    try {
      final matches = await ref.read(localDbProvider).searchSellable(text);
      if (!mounted) return;
      if (matches.isEmpty) {
        _notify(messenger, 'No product matches “$text”', error: true);
      } else if (matches.length == 1) {
        _add(matches.single);
      } else {
        _search.text = text;
        if (MediaQuery.sizeOf(context).width < 900) await _browse();
      }
    } finally {
      if (mounted) setState(() => _pending--);
    }
  }

  /// One piece; for a product sold by a measure, asks how much first.
  Future<void> _add(Product product) async {
    var qty = 1.0;
    if (isMeasured(product.unit)) {
      final amount = await showAmountDialog(context, product);
      if (amount == null || !mounted) return;
      qty = amount;
    }
    ref.read(cartProvider.notifier).add(product, qty: qty);
    setState(() => _lastAddedId = product.id);
  }

  void _notify(ScaffoldMessengerState messenger, String message, {bool error = false}) {
    final scheme = Theme.of(context).colorScheme;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          // Keep clear of the Charge button: narrow on wide screens, and above
          // the totals footer on phones.
          width: MediaQuery.sizeOf(context).width >= 900 ? 440 : null,
          margin: MediaQuery.sizeOf(context).width >= 900 ? null : const EdgeInsets.fromLTRB(16, 0, 16, 190),
          content: Row(
            children: [
              Icon(error ? Icons.error_outline : Icons.info_outline, color: scheme.onInverseSurface, size: 20),
              const SizedBox(width: 12),
              Expanded(child: Text(message)),
            ],
          ),
        ),
      );
  }

  Future<void> _charge() async {
    final lines = ref.read(cartProvider);
    final sale = await showCheckoutDialog(context, lines);
    if (sale == null || !mounted) return;
    final names = {for (final l in lines) l.product.id: l.product.name};
    ref.read(cartProvider.notifier).clear();
    setState(() => _lastAddedId = null);
    // Today's totals changed (the product grid follows the local catalog).
    ref.invalidate(daySummaryProvider);
    ref.invalidate(daySalesProvider);

    // The receipt prints while the cashier sees it; a printer problem never
    // holds up the sale.
    final printer = ref.read(receiptPrinterProvider);
    final job = ReceiptPrintJob(printer, ref.read(salesApiProvider), sale);
    final settings = await printer.settings();
    Future<String?>? printing;
    if (settings.isSet && settings.autoPrint) {
      printing = job.print(drawer: true);
    } else if (sale.payments.any((p) => p.method == PaymentMethod.cash)) {
      unawaited(printer.openDrawer().catchError((_) {}));
    }
    if (!mounted) return;
    await showReceiptDialog(
      context,
      sale,
      productNames: names,
      closeLabel: 'New sale',
      onPrint: settings.isSet ? () => job.print(drawer: true) : null,
      printing: printing,
    );
  }

  /// Signs out, after a warning if this cashier's sales are still waiting
  /// to upload: they stay on the till but need this cashier or a manager to
  /// sign in again to upload.
  Future<void> _logout() async {
    final user = ref.read(authControllerProvider).value?.user;
    final waiting = (ref.read(outboxProvider).value ?? const [])
        .where((s) => !s.rejected && (s.cashierId == user?.id))
        .length;
    if (waiting > 0 && user != null && !user.role.canViewDashboard) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Sales not uploaded yet'),
          content: Text(
            '$waiting of your sales are saved on this till but haven’t reached the server. '
            'They’ll upload the next time you or a manager signs in here.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Stay signed in')),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Sign out')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await ref.read(authControllerProvider.notifier).logout();
  }

  Future<void> _browse() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SizedBox(
      height: MediaQuery.sizeOf(sheetContext).height * 0.8,
      child: ProductPicker(
        search: _search,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        onPick: (p) {
          _add(p);
          Navigator.of(sheetContext).pop();
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).value?.user;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final scheme = Theme.of(context).colorScheme;

    final appBar = AppBar(
      titleSpacing: 16,
      title: Row(
        children: [
          const AppLogo(size: 30),
          const SizedBox(width: 10),
          // An owner with several shops switches between them here; the
          // sale in progress belongs to the shop it was started in.
          if (ServerAddress.changeable)
            Flexible(child: ShopSwitcher(onSwitched: () => ref.read(cartProvider.notifier).clear()))
          else
            const Flexible(child: Text('Point of Sale', overflow: TextOverflow.ellipsis)),
        ],
      ),
      actions: [
        const SyncIndicator(),
        const SizedBox(width: 4),
        // Pro: worker hours and credit sales.
        ClockButton(compact: !wide),
        const SizedBox(width: 4),
        if (ref.watch(licenseInfoProvider).has(Feature.creditSales))
          IconButton(
            tooltip: 'Credit: customers who owe',
            icon: const Icon(Icons.account_balance_wallet_outlined),
            onPressed: () => context.push('/credit'),
          ),
        const _TodayButton(),
        const SizedBox(width: 8),
        if (user != null) _UserMenu(user: user, onLogout: _logout),
        const SizedBox(width: 12),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(2),
        child: _pending > 0 ? const LinearProgressIndicator(minHeight: 2) : const Divider(height: 2, thickness: 1),
      ),
    );

    if (wide) {
      return Scaffold(
        appBar: appBar,
        body: Row(
          children: [
            Expanded(
              child: BarcodeInput(
                onBarcode: _onBarcode,
                onText: _searchByName,
                scanning: ref.watch(canScanProvider),
                onScanLocked: () => showScanLocked(context, ref),
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
                hintText: 'Scan a barcode, or type a name and press Enter',
                child: ProductPicker(onPick: _add, search: _search, padding: const EdgeInsets.fromLTRB(24, 0, 24, 24)),
              ),
            ),
            Container(
              width: 420,
              decoration: BoxDecoration(
                color: scheme.surface,
                border: Border(left: BorderSide(color: scheme.outlineVariant)),
              ),
              child: _OrderPanel(lastAddedId: _lastAddedId, onCharge: _charge),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: appBar,
      body: BarcodeInput(
        onBarcode: _onBarcode,
        onText: _searchByName,
        scanning: ref.watch(canScanProvider),
        onScanLocked: () => showScanLocked(context, ref),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        hintText: 'Scan, or type a name or barcode',
        child: _OrderPanel(lastAddedId: _lastAddedId, onCharge: _charge, onBrowse: _browse, compact: true),
      ),
    );
  }
}

/// The current sale: header, lines and the totals footer with the charge
/// button.
class _OrderPanel extends ConsumerWidget {
  const _OrderPanel({required this.lastAddedId, required this.onCharge, this.onBrowse, this.compact = false});

  final String? lastAddedId;
  final VoidCallback onCharge;
  final VoidCallback? onBrowse;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final lines = ref.watch(cartProvider);
    final count = cartItemCount(lines);
    final total = cartTotalCents(lines);
    final tax = cartTaxCents(lines);
    final hPad = compact ? 16.0 : 20.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, compact ? 8 : 20, hPad - 8, 8),
          // Fixed height so the list doesn't jump when the clear button appears.
          child: SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Current sale',
                          style: theme.textTheme.titleMedium,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      StatusPill(count == 1 ? '1 item' : '$count items'),
                    ],
                  ),
                ),
                if (onBrowse != null)
                  TextButton.icon(
                    onPressed: onBrowse,
                    icon: const Icon(Icons.grid_view_rounded, size: 18),
                    label: const Text('Add item'),
                  ),
                if (lines.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear sale',
                    icon: const Icon(Icons.delete_outline, size: 20),
                    onPressed: () => ref.read(cartProvider.notifier).clear(),
                  ),
              ],
            ),
          ),
        ),
        const Divider(),
        Expanded(
          child: lines.isEmpty
              ? EmptyState(
                  icon: Icons.shopping_basket_outlined,
                  title: 'No items yet',
                  message: compact ? 'Scan a barcode or tap “Add item”.' : 'Scan a barcode or tap a product to start.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: lines.length,
                  separatorBuilder: (_, _) => Divider(indent: hPad, endIndent: hPad),
                  itemBuilder: (context, i) => _CartLineTile(
                    line: lines[i],
                    highlighted: lines[i].product.id == lastAddedId,
                    horizontalPadding: hPad,
                  ),
                ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(hPad, 16, hPad, 16),
          decoration: BoxDecoration(
            color: compact ? scheme.surface : scheme.surfaceContainer,
            border: Border(top: BorderSide(color: scheme.outlineVariant)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!compact) ...[
                  _SummaryRow('Subtotal', formatCents(total - tax)),
                  const SizedBox(height: 6),
                  _SummaryRow('Tax (included)', formatCents(tax)),
                  const SizedBox(height: 12),
                  const Divider(),
                  const SizedBox(height: 12),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Total', style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
                          if (compact)
                            Text(
                              'incl. ${formatCents(tax)} tax',
                              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                    Text(
                      formatCents(total),
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: lines.isEmpty ? null : onCharge,
                    icon: const Icon(Icons.payments_outlined),
                    label: Text(lines.isEmpty ? 'Charge' : 'Charge ${formatCents(total)}'),
                    style: FilledButton.styleFrom(textStyle: theme.textTheme.titleMedium),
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

class _SummaryRow extends StatelessWidget {
  const _SummaryRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
        Text(value, style: theme.textTheme.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
      ],
    );
  }
}

class _CartLineTile extends ConsumerWidget {
  const _CartLineTile({required this.line, required this.highlighted, required this.horizontalPadding});

  final CartLine line;
  final bool highlighted;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cart = ref.read(cartProvider.notifier);
    final id = line.product.id;
    final tabular = const [FontFeature.tabularFigures()];

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      color: highlighted ? scheme.primaryContainer.withValues(alpha: 0.45) : Colors.transparent,
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: 10),
      child: Row(
        children: [
          ProductAvatar(product: line.product, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.product.name,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  line.product.trackStock
                      ? '${formatCents(line.product.priceCents)} ${perUnit(line.product.unit)} · '
                            '${formatQtyIn(line.product.stockQty - line.qty, line.product.unit)} left after sale'
                      : '${formatCents(line.product.priceCents)} ${perUnit(line.product.unit)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant, fontFeatures: tabular),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isMeasured(line.product.unit))
            _AmountButton(
              line: line,
              onChange: () async {
                final amount = await showAmountDialog(context, line.product, current: line.qty);
                if (amount != null) cart.setQty(id, amount);
              },
              onRemove: () => cart.setQty(id, 0),
            )
          else
            _QtyStepper(
              qty: line.qty,
              onMinus: () => cart.setQty(id, line.qty - 1),
              onPlus: () => cart.setQty(id, line.qty + 1),
            ),
          SizedBox(
            width: 76,
            child: Text(
              formatCents(line.lineTotalCents),
              textAlign: TextAlign.end,
              style: theme.textTheme.titleSmall?.copyWith(fontFeatures: tabular),
            ),
          ),
        ],
      ),
    );
  }
}

/// A measured line's amount ("2.5 m"): tap to change it, or take it out.
class _AmountButton extends StatelessWidget {
  const _AmountButton({required this.line, required this.onChange, required this.onRemove});

  final CartLine line;
  final VoidCallback onChange;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Remove',
            onPressed: onRemove,
            icon: const Icon(Icons.delete_outline, size: 16),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
          ),
          Tooltip(
            message: 'Change the amount',
            child: InkWell(
              onTap: onChange,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text(
                  formatQtyIn(line.qty, line.product.unit),
                  style: theme.textTheme.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QtyStepper extends StatelessWidget {
  const _QtyStepper({required this.qty, required this.onMinus, required this.onPlus});

  final double qty;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget button(IconData icon, String tip, VoidCallback onTap) => IconButton(
      tooltip: tip,
      onPressed: onTap,
      icon: Icon(icon, size: 16),
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      padding: EdgeInsets.zero,
    );
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(qty <= 1 ? Icons.delete_outline : Icons.remove, qty <= 1 ? 'Remove' : 'Remove one', onMinus),
          SizedBox(
            width: 26,
            child: Text(
              formatQty(qty),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
          button(Icons.add, 'Add one', onPlus),
        ],
      ),
    );
  }
}

class _UserMenu extends StatelessWidget {
  const _UserMenu({required this.user, required this.onLogout});

  final User user;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    return PopupMenuButton<void>(
      tooltip: 'Account',
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        PopupMenuItem(
          onTap: () => context.push('/printer'),
          child: const Row(
            children: [Icon(Icons.print_outlined, size: 18), SizedBox(width: 12), Text('Receipt printer')],
          ),
        ),
        changePasswordMenuItem(context),
        ...helpMenuItems(context),
        PopupMenuItem(
          onTap: onLogout,
          child: const Row(children: [Icon(Icons.logout, size: 18), SizedBox(width: 12), Text('Sign out')]),
        ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (wide) ...[
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(user.name, style: theme.textTheme.labelLarge),
                Text('On the till', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
            const SizedBox(width: 10),
          ],
          CircleAvatar(
            radius: 16,
            backgroundColor: scheme.primaryContainer,
            child: Text(
              initials(user.name),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onPrimaryContainer),
            ),
          ),
        ],
      ),
    );
  }
}

/// Today's takings at a glance; opens the end-of-day view.
class _TodayButton extends ConsumerWidget {
  const _TodayButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(daySummaryProvider(DayRange.today())).value;
    if (MediaQuery.sizeOf(context).width < 600) {
      return IconButton(
        tooltip: today == null ? 'End of day' : 'Today: ${formatCents(today.totalCents)}',
        icon: const Icon(Icons.receipt_long_outlined),
        onPressed: () => context.push('/today'),
      );
    }
    return OutlinedButton.icon(
      onPressed: () => context.push('/today'),
      icon: const Icon(Icons.receipt_long_outlined, size: 18),
      label: Text(today == null ? 'Today' : 'Today · ${formatCents(today.totalCents)}'),
    );
  }
}
