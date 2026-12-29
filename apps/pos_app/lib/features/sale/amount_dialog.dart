import 'package:core/core.dart';
import 'package:flutter/material.dart';

/// Asks how much of a product sold by a measure the customer takes: 2.5 m of
/// cable, 0.75 kg of meat. Shows the line's price as it's typed. Returns the
/// amount, or null if cancelled.
Future<double?> showAmountDialog(BuildContext context, Product product, {double? current}) => showDialog<double>(
  context: context,
  builder: (_) => _AmountDialog(product: product, current: current),
);

class _AmountDialog extends StatefulWidget {
  const _AmountDialog({required this.product, this.current});

  final Product product;
  final double? current;

  @override
  State<_AmountDialog> createState() => _AmountDialogState();
}

class _AmountDialogState extends State<_AmountDialog> {
  late final _amount = TextEditingController(text: widget.current == null ? '' : formatQty(widget.current!));
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  double? get _value {
    final q = parseQty(_amount.text.replaceAll(',', '.'));
    return q == null || q <= 0 ? null : q;
  }

  void _done() {
    final q = _value;
    if (q == null) {
      setState(() => _error = 'Enter an amount, like 2.5');
      return;
    }
    Navigator.pop(context, q);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final unit = unitShort(p.unit);
    final q = _value;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('How much ${p.name}?'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${formatCents(p.priceCents)} ${perUnit(p.unit)}', style: theme.textTheme.bodyMedium),
            const SizedBox(height: 16),
            TextField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textInputAction: TextInputAction.done,
              style: theme.textTheme.headlineSmall,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _done(),
              decoration: InputDecoration(
                labelText: 'Amount',
                hintText: 'e.g. 2.5',
                suffixText: unit,
                errorText: _error,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              q == null
                  ? ' '
                  : '${formatQtyIn(q, p.unit)} × ${formatCents(p.priceCents)} = '
                        '${formatCents((p.priceCents * q).round())}',
              style: theme.textTheme.titleMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _done, child: Text(widget.current == null ? 'Add to sale' : 'Change')),
      ],
    );
  }
}
