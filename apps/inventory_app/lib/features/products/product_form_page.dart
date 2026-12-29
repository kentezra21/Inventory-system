import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ui/format.dart';
import '../capture/capture_mode.dart';
import '../stock/stock_providers.dart';
import 'barcode_tools.dart';

/// Creates a product (optionally pre-filled with a scanned [barcode]) or edits
/// an existing [product]. Pops with the saved [Product]. A new product can
/// start with an opening stock, recorded as received stock.
class ProductFormPage extends ConsumerStatefulWidget {
  const ProductFormPage({super.key, this.barcode, this.product});

  final String? barcode;
  final Product? product;

  @override
  ConsumerState<ProductFormPage> createState() => _ProductFormPageState();
}

class _ProductFormPageState extends ConsumerState<ProductFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final Product? _p = widget.product;
  late final _sku = TextEditingController(text: _p?.sku);
  late final _name = TextEditingController(text: _p?.name);
  late final _description = TextEditingController(text: _p?.description);
  late final _price = TextEditingController(text: _p == null ? '' : formatCents(_p.priceCents));
  late final _cost = TextEditingController(text: _p == null ? '' : formatCents(_p.costCents));
  late final _tax = TextEditingController(text: _p == null ? '0' : (_p.taxRateBp / 100).toString());
  late final _barcode = TextEditingController(text: widget.barcode ?? '');
  late final _reorder = TextEditingController(text: _p == null ? '0' : formatQty(_p.reorderLevel));
  final _opening = TextEditingController(text: '0');
  late bool _trackStock = _p?.trackStock ?? true;
  late String _unit = _p?.unit ?? 'pcs';
  late bool _active = _p?.active ?? true;
  bool _busy = false;
  bool _generating = false;
  String? _error;

  bool get _editing => _p != null;

  @override
  void initState() {
    super.initState();
    // Keep the margin preview and the barcode type live.
    _price.addListener(_refresh);
    _cost.addListener(_refresh);
    _barcode.addListener(_refresh);
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    for (final c in [_sku, _name, _description, _price, _cost, _tax, _barcode, _reorder, _opening]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _generate() async {
    if (!await checkBarcodeLabels(context, ref)) return;
    setState(() => _generating = true);
    try {
      _barcode.text = await newStoreBarcode(ref);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final opening = !_editing && _trackStock ? (parseQty(_opening.text) ?? 0) : 0.0;
    // Opening stock is a stock entry: check capture mode before creating anything.
    if (opening > 0 && !await ensureCapture(context)) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = ref.read(productsApiProvider);
    final price = parseCents(_price.text)!;
    final cost = parseCents(_cost.text) ?? 0;
    final tax = (double.parse(_tax.text.trim()) * 100).round();
    final reorder = _trackStock ? (parseQty(_reorder.text) ?? 0) : null;
    try {
      final Product saved;
      if (_p case final p?) {
        final changes = <String, dynamic>{
          if (_sku.text.trim() != p.sku) 'sku': _sku.text.trim(),
          if (_name.text.trim() != p.name) 'name': _name.text.trim(),
          if (_description.text.trim() != p.description) 'description': _description.text.trim(),
          if (price != p.priceCents) 'price_cents': price,
          if (cost != p.costCents) 'cost_cents': cost,
          if (tax != p.taxRateBp) 'tax_rate_bp': tax,
          if (_trackStock != p.trackStock) 'track_stock': _trackStock,
          if (_active != p.active) 'active': _active,
          if (reorder != null && reorder != p.reorderLevel) 'reorder_level': reorder,
          if (_unit != p.unit) 'unit': _unit,
        };
        saved = changes.isEmpty ? p : await api.update(p.id, changes);
      } else {
        final barcode = normalizeBarcode(_barcode.text);
        saved = await api.create(
          ProductDraft(
            sku: _sku.text.trim(),
            name: _name.text.trim(),
            description: _description.text.trim(),
            priceCents: price,
            costCents: cost,
            taxRateBp: tax,
            trackStock: _trackStock,
            reorderLevel: reorder ?? 0,
            barcodes: [?barcode],
            unit: _unit,
          ),
        );
        if (opening > 0) {
          try {
            await ref.read(inventoryApiProvider).receive({saved.id: opening}, note: 'Opening stock');
            invalidateStock(ref);
          } on ApiException catch (e) {
            // The product exists now; say what happened to its stock.
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  duration: const Duration(seconds: 8),
                  content: Text(
                    '${saved.name} was created, but its opening stock wasn’t saved: ${e.message} '
                    'Add it with Receive stock.',
                  ),
                ),
              );
            }
          }
        }
      }
      if (mounted) _leave(saved);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Back to where the form was opened from, or (opened by its address) to
  /// the product, or the products list.
  void _leave(Product? saved) {
    if (context.canPop()) {
      context.pop(saved);
    } else {
      context.go(saved == null ? '/products' : '/products/${saved.id}');
    }
  }

  String? _required(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;

  String? _money(String? v, {bool required = false}) {
    if (v == null || v.trim().isEmpty) return required ? 'Required' : null;
    return parseCents(v) == null ? 'Enter an amount like 12.50' : null;
  }

  String? _taxRate(String? v) {
    final n = double.tryParse(v?.trim() ?? '');
    return (n == null || n < 0 || n > 100) ? 'Enter a percentage 0–100' : null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 600;
    const gap = SizedBox(height: 16);

    Widget pair(Widget a, Widget b) => wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: 12),
              Expanded(child: b),
            ],
          )
        : Column(children: [a, gap, b]);

    final price = parseCents(_price.text);
    final cost = parseCents(_cost.text) ?? 0;
    final margin = (price == null || price == 0) ? null : (price - cost) / price;

    final cancel = OutlinedButton(onPressed: _busy ? null : () => _leave(null), child: const Text('Cancel'));
    final save = FilledButton(
      onPressed: _busy ? null : _save,
      child: _busy
          ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : Text(_editing ? 'Save changes' : 'Create product'),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? 'Edit product' : 'New product'),
        bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider()),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, size: 18, color: theme.colorScheme.error),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                      ),
                    ],
                  ),
                ),
              Row(
                children: wide
                    ? [const Spacer(), cancel, const SizedBox(width: 8), save]
                    : [Expanded(child: cancel), const SizedBox(width: 8), Expanded(flex: 2, child: save)],
              ),
            ],
          ),
        ),
      ),
      body: Form(
        key: _formKey,
        child: PageBody(
          maxWidth: 720,
          children: [
            if (!_editing) ...[const _Intro(), gap],
            _Section(
              title: 'Basics',
              subtitle: 'How the product appears in the catalog and on receipts.',
              children: [
                TextFormField(
                  controller: _name,
                  autofocus: !_editing,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Fresh Milk 500ml'),
                  validator: _required,
                ),
                gap,
                TextFormField(
                  controller: _sku,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'SKU', hintText: 'e.g. MILK-500'),
                  validator: _required,
                ),
                gap,
                TextFormField(
                  controller: _description,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: 'Description (optional)', alignLabelWithHint: true),
                ),
              ],
            ),
            gap,
            _Section(
              title: 'Pricing',
              subtitle: 'Amounts in your local currency.',
              children: [
                DropdownButtonFormField<String>(
                  initialValue: _unit,
                  decoration: const InputDecoration(
                    labelText: 'Sold by',
                    helperText: 'Pieces, or a measure for cable, pipe, nails by weight, paint… Measures take decimals.',
                    helperMaxLines: 2,
                  ),
                  items: [for (final u in unitCodes) DropdownMenuItem(value: u, child: Text(unitLabel(u)))],
                  onChanged: _busy ? null : (u) => setState(() => _unit = u ?? 'pcs'),
                ),
                gap,
                pair(
                  TextFormField(
                    controller: _price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: isMeasured(_unit) ? 'Selling price ${perUnit(_unit)}' : 'Selling price',
                      hintText: '0.00',
                    ),
                    validator: (v) => _money(v, required: true),
                  ),
                  TextFormField(
                    controller: _cost,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Unit cost', hintText: '0.00'),
                    validator: _money,
                  ),
                ),
                gap,
                pair(
                  TextFormField(
                    controller: _tax,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Tax rate', suffixText: '%'),
                    validator: _taxRate,
                  ),
                  _MarginPreview(margin: margin, profitCents: price == null ? null : price - cost),
                ),
              ],
            ),
            gap,
            if (!_editing) ...[
              _Section(
                title: 'Barcode',
                subtitle:
                    'Scan the barcode on the packet. No barcode? Generate one, then print labels for it from the '
                    'product page.',
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _barcode,
                          decoration: InputDecoration(
                            labelText: 'Barcode (optional)',
                            prefixIcon: const Icon(Icons.qr_code_2, size: 20),
                            helperText: switch (normalizeBarcode(_barcode.text)) {
                              null => null,
                              final code => 'Prints as ${barcodeKindOf(code).label}',
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: OutlinedButton.icon(
                          onPressed: _busy || _generating ? null : _generate,
                          icon: _generating
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.auto_awesome_outlined, size: 18),
                          label: const Row(mainAxisSize: MainAxisSize.min, children: [Text('Generate'), ProTag()]),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              gap,
            ],
            _Section(
              title: 'Stock',
              children: [
                _Toggle(
                  title: 'Track stock',
                  subtitle: 'Count units in and out for this product.',
                  value: _trackStock,
                  onChanged: (v) => setState(() => _trackStock = v),
                ),
                if (_trackStock) ...[
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _reorder,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Reorder level',
                      suffixText: isMeasured(_unit) ? unitShort(_unit) : null,
                      helperText: 'Flag as low stock at or below this quantity. 0 turns the alert off.',
                    ),
                    validator: (v) {
                      final q = parseQty(v ?? '');
                      return (q == null || q < 0) ? 'Enter 0 or more' : null;
                    },
                  ),
                  if (!_editing) ...[
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _opening,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Opening stock',
                        suffixText: isMeasured(_unit) ? unitShort(_unit) : null,
                        prefixIcon: const Icon(Icons.inventory_2_outlined, size: 20),
                        helperText: 'How many you have right now. Saved as received stock. Leave 0 if none.',
                        helperMaxLines: 2,
                      ),
                      validator: (v) {
                        final q = parseQty(v ?? '');
                        return (q == null || q < 0) ? 'Enter 0 or more' : null;
                      },
                    ),
                  ],
                  const SizedBox(height: 8),
                ],
                if (_editing) ...[
                  const Divider(),
                  _Toggle(
                    title: 'Active',
                    subtitle: 'Inactive products can’t be sold at the till.',
                    value: _active,
                    onChanged: (v) => setState(() => _active = v),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Says what creating a product does, and where quantities go later.
class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: scheme.onPrimaryContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'This adds the product to your list so the till can sell it. If you already have some, enter how '
              'many under Opening stock. When more arrive later, use Receive stock.',
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onPrimaryContainer),
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, this.subtitle, required this.children});

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
            const SizedBox(height: 20),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _MarginPreview extends StatelessWidget {
  const _MarginPreview({required this.margin, required this.profitCents});

  final double? margin;
  final int? profitCents;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final negative = (margin ?? 0) < 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: negative ? scheme.errorContainer : scheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            negative ? Icons.trending_down : Icons.trending_up,
            size: 20,
            color: negative ? scheme.onErrorContainer : scheme.onPrimaryContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Margin ${percent(margin)}',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: negative ? scheme.onErrorContainer : scheme.onPrimaryContainer,
                  ),
                ),
                Text(
                  profitCents == null ? 'Enter a price' : '${formatCents(profitCents!)} profit per unit',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: negative ? scheme.onErrorContainer : scheme.onPrimaryContainer,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.title, required this.subtitle, required this.value, required this.onChanged});

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: Theme.of(context).textTheme.titleSmall),
      subtitle: Text(subtitle),
      value: value,
      onChanged: onChanged,
    );
  }
}
