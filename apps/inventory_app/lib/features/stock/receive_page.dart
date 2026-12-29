import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../capture/capture_mode.dart';
import 'product_search_dialog.dart';
import 'stock_providers.dart';

/// Receives a delivery: scan items as they're unpacked (scanning again adds
/// one), adjust quantities, then save everything in one batch. Pops with
/// true when stock was received.
class ReceivePage extends ConsumerStatefulWidget {
  const ReceivePage({super.key});

  @override
  ConsumerState<ReceivePage> createState() => _ReceivePageState();
}

class _Line {
  _Line(this.product) : qty = TextEditingController(text: '1');

  final Product product;
  final TextEditingController qty;

  /// When these goods expire (Pro: expiry tracking).
  DateTime? expiry;
}

class _ReceivePageState extends ConsumerState<ReceivePage> {
  final _lines = <_Line>[];
  final _note = TextEditingController();
  int _pending = 0;
  bool _busy = false;
  bool _done = false; // saved or discarded: leaving needs no confirmation
  String? _error;

  @override
  void dispose() {
    for (final l in _lines) {
      l.qty.dispose();
    }
    _note.dispose();
    super.dispose();
  }

  void _add(Product p) {
    if (!p.trackStock) {
      _snack('${p.name} doesn’t track stock. Turn on stock tracking on its product page first.');
      return;
    }
    setState(() {
      _error = null;
      final i = _lines.indexWhere((l) => l.product.id == p.id);
      if (i == -1) {
        _lines.insert(0, _Line(p));
      } else {
        final line = _lines.removeAt(i);
        line.qty.text = formatQty((parseQty(line.qty.text) ?? 0) + 1);
        _lines.insert(0, line);
      }
    });
  }

  Future<void> _onBarcode(String code) async {
    setState(() => _pending++);
    try {
      final p = await ref.read(productsApiProvider).byBarcode(code);
      if (!mounted) return;
      if (p == null) {
        _snack(
          'Unknown barcode $code',
          action: SnackBarAction(label: 'Create product', onPressed: () => _createFor(code)),
        );
      } else {
        _add(p);
      }
    } on ApiException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => _pending--);
    }
  }

  Future<void> _createFor(String code) async {
    final created = await context.push<Product>('/products/new?barcode=${Uri.encodeQueryComponent(code)}');
    if (created != null && mounted) _add(created);
  }

  Future<void> _search() async {
    final p = await showProductSearchDialog(context);
    if (p != null && mounted) _add(p);
  }

  void _remove(_Line line) => setState(() {
    _lines.remove(line);
    line.qty.dispose();
  });

  void _snack(String message, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), action: action));
  }

  double get _units => _lines.fold(0, (sum, l) => sum + (parseQty(l.qty.text) ?? 0));

  Future<void> _save() async {
    final quantities = <String, double>{};
    for (final l in _lines) {
      final q = parseQty(l.qty.text);
      if (q == null || q <= 0) {
        setState(() => _error = 'Check the quantity for ${l.product.name}');
        return;
      }
      quantities[l.product.id] = q;
    }
    if (!await ensureCapture(context) || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(inventoryApiProvider)
          .receive(
            quantities,
            note: _note.text.trim(),
            expiry: {
              for (final l in _lines)
                if (l.expiry != null) l.product.id: l.expiry!,
            },
          );
      invalidateStock(ref);
      if (!mounted) return;
      _snack('Received ${formatQty(_units)} units across ${_lines.length} products');
      _leave(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard this delivery?'),
        content: const Text('The items you’ve scanned haven’t been received yet.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Keep scanning')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Discard')),
        ],
      ),
    );
    if (leave == true && mounted) _leave(false);
  }

  void _leave(bool received) {
    setState(() => _done = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Opened directly (e.g. a web link) there's nothing to pop back to.
      context.canPop() ? context.pop(received) : context.go('/stock');
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final gutter = MediaQuery.sizeOf(context).width >= 900 ? 32.0 : 16.0;

    return PopScope(
      canPop: _lines.isEmpty || _done,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Receive stock'),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: _pending > 0 ? const LinearProgressIndicator(minHeight: 2) : const Divider(height: 2, thickness: 1),
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: BoxDecoration(
              color: scheme.surface,
              border: Border(top: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(_error!, style: TextStyle(color: scheme.error)),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _lines.isEmpty
                            ? 'Nothing scanned yet'
                            : '${_lines.length} ${_lines.length == 1 ? 'product' : 'products'} · '
                                  '${formatQty(_units)} units',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: _busy || _lines.isEmpty ? null : _save,
                      icon: _busy
                          ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.check, size: 18),
                      label: const Text('Receive stock'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 820 + 2 * gutter),
            child: BarcodeInput(
              onBarcode: _onBarcode,
              enabled: !_busy,
              scanning: ref.watch(canScanProvider),
              onScanLocked: () => showScanLocked(context, ref),
              padding: EdgeInsets.fromLTRB(gutter, gutter, gutter, 0),
              hintText: 'Scan items as you unpack them',
              child: PageBody(
                maxWidth: 820,
                children: [
                  ClipRRect(borderRadius: BorderRadius.circular(10), child: const CaptureBanner()),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _note,
                    decoration: const InputDecoration(
                      labelText: 'Supplier or invoice (optional)',
                      prefixIcon: Icon(Icons.local_shipping_outlined, size: 20),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
                          child: Row(
                            children: [
                              Expanded(child: Text('Items', style: theme.textTheme.titleMedium)),
                              TextButton.icon(
                                onPressed: _busy ? null : _search,
                                icon: const Icon(Icons.search, size: 18),
                                label: Text(wide ? 'Add without barcode' : 'Search'),
                              ),
                            ],
                          ),
                        ),
                        const Divider(),
                        if (_lines.isEmpty)
                          const EmptyState(
                            icon: Icons.qr_code_scanner,
                            title: 'Scan the first item',
                            message: 'Each scan adds one unit. Scan again or edit the quantity for more.',
                          ),
                        for (final (i, line) in _lines.indexed) ...[
                          if (i > 0) const Divider(),
                          _LineRow(
                            key: ObjectKey(line),
                            line: line,
                            onChanged: () => setState(() => _error = null),
                            onRemove: () => _remove(line),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LineRow extends ConsumerWidget {
  const _LineRow({super.key, required this.line, required this.onChanged, required this.onRemove});

  final _Line line;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  void _step(double by) {
    final next = (parseQty(line.qty.text) ?? 0) + by;
    if (next > 0) {
      line.qty.text = formatQty(next).replaceAll(',', '');
      onChanged();
    }
  }

  Future<void> _pickExpiry(BuildContext context, WidgetRef ref) async {
    final license = ref.read(licenseInfoProvider);
    if (!license.has(Feature.expiryTracking)) {
      await showContactSupport(context, license, feature: Feature.expiryTracking);
      return;
    }
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: line.expiry ?? now.add(const Duration(days: 7)),
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now.add(const Duration(days: 365 * 5)),
      helpText: 'Expires on',
    );
    if (picked != null) {
      line.expiry = picked;
      onChanged();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final p = line.product;
    final dated = ref.watch(licenseInfoProvider).has(Feature.expiryTracking);
    // Phones skip the steppers: scanning again adds one, and the field is editable.
    final roomy = MediaQuery.sizeOf(context).width >= 600;
    Widget stepButton(IconData icon, String tip, double by) => IconButton(
      tooltip: tip,
      icon: Icon(icon, size: 18),
      visualDensity: VisualDensity.compact,
      onPressed: () => _step(by),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
      child: Row(
        children: [
          ProductAvatar(product: p, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.name, style: theme.textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  '${formatQtyIn(p.stockQty, p.unit)} on hand'
                  '${line.expiry == null ? '' : ' · expires ${line.expiry!.day}/${line.expiry!.month}/${line.expiry!.year}'}',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: dated ? 'Expiry date' : 'Expiry dates: pay more to unlock',
            visualDensity: VisualDensity.compact,
            icon: Icon(
              dated ? (line.expiry == null ? Icons.event_outlined : Icons.event_available) : Icons.lock_clock_outlined,
              size: 20,
              color: line.expiry != null ? theme.colorScheme.primary : null,
            ),
            onPressed: () => _pickExpiry(context, ref),
          ),
          if (roomy) stepButton(Icons.remove, 'One less', -1),
          SizedBox(
            width: 64,
            child: TextField(
              controller: line.qty,
              textAlign: TextAlign.center,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => onChanged(),
              decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 10)),
            ),
          ),
          if (roomy) stepButton(Icons.add, 'One more', 1),
          IconButton(tooltip: 'Remove line', icon: const Icon(Icons.close, size: 18), onPressed: onRemove),
        ],
      ),
    );
  }
}
