import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cart.dart';
import 'catalog.dart';

/// The till: scan or tap items into the cart. On wide screens the product
/// grid and the order sit side by side; on phones the order fills the screen
/// and products open in a sheet. Checkout and offline mode come in later phases.
class SalePage extends ConsumerStatefulWidget {
  const SalePage({super.key});

  @override
  ConsumerState<SalePage> createState() => _SalePageState();
}

class _SalePageState extends ConsumerState<SalePage> {
  int _pending = 0;
  String? _lastAddedId;

  Future<void> _onBarcode(String code) async {
    setState(() => _pending++);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final product = await ref.read(productsApiProvider).byBarcode(code);
      if (product == null) {
        _notify(messenger, 'Unknown barcode $code', error: true);
      } else if (!product.active) {
        _notify(messenger, '${product.name} is not for sale', error: true);
      } else {
        _add(product);
      }
    } on ApiException catch (e) {
      _notify(messenger, e.message, error: true);
    } finally {
      if (mounted) setState(() => _pending--);
    }
  }

  void _add(Product product) {
    ref.read(cartProvider.notifier).add(product);
    setState(() => _lastAddedId = product.id);
  }

  void _notify(ScaffoldMessengerState messenger, String message, {bool error = false}) {
    final scheme = Theme.of(context).colorScheme;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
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

  void _charge() => _notify(
    ScaffoldMessenger.of(context),
    'Checkout and payments arrive in the next phase. The cart is kept for now.',
  );

  Future<void> _browse() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SizedBox(
      height: MediaQuery.sizeOf(sheetContext).height * 0.8,
      child: ProductPicker(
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
      title: const Row(
        children: [
          AppLogo(icon: Icons.point_of_sale_rounded, size: 30),
          SizedBox(width: 10),
          Text('Point of Sale'),
        ],
      ),
      actions: [
        if (user != null) _UserMenu(user: user, onLogout: () => ref.read(authControllerProvider.notifier).logout()),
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
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
                hintText: 'Scan, or type a barcode and press Enter',
                child: ProductPicker(onPick: _add, padding: const EdgeInsets.fromLTRB(24, 0, 24, 24)),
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
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        hintText: 'Scan or type a barcode',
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
                  '${formatCents(line.product.priceCents)} each',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant, fontFeatures: tabular),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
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

class _QtyStepper extends StatelessWidget {
  const _QtyStepper({required this.qty, required this.onMinus, required this.onPlus});

  final int qty;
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
          button(qty == 1 ? Icons.delete_outline : Icons.remove, qty == 1 ? 'Remove' : 'Remove one', onMinus),
          SizedBox(
            width: 26,
            child: Text(
              '$qty',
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
