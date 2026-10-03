import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Creates a product, optionally pre-filled with a scanned barcode. Pops with
/// the created [Product].
class CreateProductPage extends ConsumerStatefulWidget {
  const CreateProductPage({super.key, this.barcode});

  final String? barcode;

  @override
  ConsumerState<CreateProductPage> createState() => _CreateProductPageState();
}

class _CreateProductPageState extends ConsumerState<CreateProductPage> {
  final _formKey = GlobalKey<FormState>();
  final _sku = TextEditingController();
  final _name = TextEditingController();
  final _price = TextEditingController();
  final _cost = TextEditingController();
  final _tax = TextEditingController(text: '0');
  late final _barcode = TextEditingController(text: widget.barcode ?? '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_sku, _name, _price, _cost, _tax, _barcode]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final barcode = normalizeBarcode(_barcode.text);
    try {
      final product = await ref.read(productsApiProvider).create(ProductDraft(
            sku: _sku.text.trim(),
            name: _name.text.trim(),
            priceCents: parseCents(_price.text)!,
            costCents: parseCents(_cost.text) ?? 0,
            taxRateBp: (double.parse(_tax.text.trim()) * 100).round(),
            barcodes: [?barcode],
          ));
      if (mounted) Navigator.of(context).pop(product);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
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
    const gap = SizedBox(height: 16);
    return Scaffold(
      appBar: AppBar(title: const Text('New product')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _barcode,
                    decoration: const InputDecoration(labelText: 'Barcode (optional)', border: OutlineInputBorder()),
                  ),
                  gap,
                  TextFormField(
                    controller: _sku,
                    decoration: const InputDecoration(labelText: 'SKU', border: OutlineInputBorder()),
                    validator: _required,
                  ),
                  gap,
                  TextFormField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder()),
                    validator: _required,
                  ),
                  gap,
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _price,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Price', border: OutlineInputBorder()),
                          validator: (v) => _money(v, required: true),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          controller: _cost,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Cost', border: OutlineInputBorder()),
                          validator: _money,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          controller: _tax,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Tax %', border: OutlineInputBorder()),
                          validator: _taxRate,
                        ),
                      ),
                    ],
                  ),
                  if (_error != null) ...[
                    gap,
                    Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _busy ? null : _save,
                    child: _busy
                        ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Create product'),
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
