import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../capture/capture_mode.dart';
import '../products/barcode_tools.dart';
import '../products/product_providers.dart';

/// A product added while stock taking, and whether its barcode was made here
/// (so it needs a printed label).
typedef QuickAdded = ({Product product, bool madeBarcode});

/// Adds a product while stock taking, without leaving for the product form:
/// its name, price, a barcode (scanned, typed or made here) and what's on the
/// shelf. [barcode] or [name] come from what was scanned or typed. Without
/// [withCount] (receiving a delivery, whose quantity comes next) it asks for
/// no count.
Future<QuickAdded?> showQuickAddDialog(
  BuildContext context, {
  String barcode = '',
  String name = '',
  bool withCount = true,
}) => showDialog<QuickAdded>(
  context: context,
  builder: (_) => _QuickAddDialog(barcode: barcode, name: name, withCount: withCount),
);

/// A SKU for a product added in a hurry: the first letters of its name's
/// words and the end of its barcode, like CAB-COP-4821 for "Cable copper".
String quickSku(String name, String barcode, [Random? random]) {
  final words = name
      .toUpperCase()
      .replaceAll(RegExp('[^A-Z0-9]+'), ' ')
      .trim()
      .split(' ')
      .where((w) => w.isNotEmpty)
      .take(3)
      .map((w) => w.length > 3 ? w.substring(0, 3) : w);
  final digits = barcode.replaceAll(RegExp('[^0-9]'), '');
  final tail = digits.length >= 4
      ? digits.substring(digits.length - 4)
      : List.generate(4, (_) => (random ?? Random()).nextInt(10)).join();
  final head = words.join('-');
  return '${head.isEmpty ? 'ITEM' : head}-$tail';
}

class _QuickAddDialog extends ConsumerStatefulWidget {
  const _QuickAddDialog({required this.barcode, required this.name, required this.withCount});

  final String barcode;
  final String name;
  final bool withCount;

  @override
  ConsumerState<_QuickAddDialog> createState() => _QuickAddDialogState();
}

class _QuickAddDialogState extends ConsumerState<_QuickAddDialog> {
  late final _name = TextEditingController(text: widget.name);
  final _price = TextEditingController();
  late final _barcode = TextEditingController(text: widget.barcode);
  final _count = TextEditingController();
  var _unit = 'pcs';
  var _busy = false;
  var _generating = false;
  var _madeBarcode = false;
  String? _nameError;
  String? _priceError;
  String? _barcodeError;
  String? _countError;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _price, _barcode, _count]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _make() async {
    if (!await checkBarcodeLabels(context, ref) || !mounted) return;
    setState(() => _generating = true);
    try {
      _barcode.text = await newStoreBarcode(ref);
      _madeBarcode = true;
      _barcodeError = null;
    } on ApiException catch (e) {
      _barcodeError = e.message;
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final price = parseCents(_price.text);
    final barcode = _barcode.text.trim();
    final count = !widget.withCount || _count.text.trim().isEmpty ? 0.0 : parseQty(_count.text);
    setState(() {
      _nameError = name.isEmpty ? 'Enter the product’s name' : null;
      _priceError = price == null ? 'Enter its selling price, like 250 or 99.50' : null;
      _barcodeError = barcode.isNotEmpty && normalizeBarcode(barcode) == null ? 'A barcode has no spaces' : null;
      _countError = count == null || count < 0 ? 'Enter how many are on the shelf, or leave it empty' : null;
      _error = null;
    });
    if (_nameError != null || _priceError != null || _barcodeError != null || _countError != null) return;
    if (count! > 0 && !await ensureCapture(context)) return;
    if (!mounted) return;
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final api = ref.read(productsApiProvider);
    Product? created;
    try {
      // A SKU someone else has: try another ending.
      for (var attempt = 0; created == null; attempt++) {
        try {
          created = await api.create(
            ProductDraft(
              sku: quickSku(name, attempt == 0 ? barcode : ''),
              name: name,
              priceCents: price!,
              barcodes: [if (barcode.isNotEmpty) barcode],
              unit: _unit,
            ),
          );
        } on ApiException catch (e) {
          if (!e.isConflict || e.message.contains('barcode') || attempt >= 3) rethrow;
        }
      }
      if (count > 0) {
        try {
          await ref.read(inventoryApiProvider).receive({created.id: count}, note: 'Counted while stock taking');
          created = await api.get(created.id);
        } on ApiException catch (e) {
          // The product is there; only its count is missing.
          if (mounted) {
            setState(() {
              _busy = false;
              _error = '$name was added, but its count wasn’t saved: ${e.message} Count it again from the scan screen.';
            });
          }
          invalidateProducts(ref);
          return;
        }
      }
      invalidateProducts(ref);
      navigator.pop((product: created, madeBarcode: _madeBarcode));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (e.isConflict && e.message.contains('barcode')) {
          _barcodeError = 'Another product already has this barcode. Search for it instead.';
        } else {
          _error = e.message;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return AlertDialog(
      icon: const Icon(Icons.add_box_outlined, size: 32),
      title: const Text('Add a new product'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.withCount ? 'It’s added to your products with what’s on the shelf now. ' : ''}'
                'You can fill in its cost, tax and category later on the product page.',
                style: muted,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                autofocus: widget.name.isEmpty,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. Copper cable 2.5 mm',
                  errorText: _nameError,
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _unit,
                decoration: const InputDecoration(labelText: 'Sold by'),
                items: [for (final u in unitCodes) DropdownMenuItem(value: u, child: Text(unitLabel(u)))],
                onChanged: _busy ? null : (u) => setState(() => _unit = u ?? 'pcs'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _price,
                autofocus: widget.name.isNotEmpty,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: isMeasured(_unit) ? 'Selling price ${perUnit(_unit)}' : 'Selling price',
                  hintText: '0.00',
                  errorText: _priceError,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _barcode,
                      onChanged: (_) => _madeBarcode = false,
                      decoration: InputDecoration(
                        labelText: 'Barcode',
                        hintText: 'Scan or type it, or make one',
                        errorText: _barcodeError,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton.icon(
                      onPressed: _busy || _generating ? null : _make,
                      icon: _generating
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: const Row(mainAxisSize: MainAxisSize.min, children: [Text('Make one'), ProTag()]),
                    ),
                  ),
                ],
              ),
              if (_madeBarcode) ...[
                const SizedBox(height: 4),
                Text(
                  'A new barcode for this shop. You can print it as a label once the product is saved.',
                  style: muted,
                ),
              ],
              if (widget.withCount) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _count,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  onSubmitted: (_) {
                    if (!_busy) _save();
                  },
                  decoration: InputDecoration(
                    labelText: 'On the shelf now',
                    suffixText: isMeasured(_unit) ? unitShort(_unit) : null,
                    hintText: 'How many you counted',
                    errorText: _countError,
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Adding…' : 'Add product')),
      ],
    );
  }
}
