import 'package:core/core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../capture/capture_mode.dart';

import 'stock_providers.dart';

enum StockAction { receive, count, remove }

const _removeReasons = ['Damaged', 'Broken', 'Expired', 'Lost or stolen', 'Used in store', 'Other'];

/// Receives, counts or removes stock for one product. Returns true when
/// stock changed (caches are already refreshed).
Future<bool> showStockDialog(
  BuildContext context, {
  required String productId,
  required String productName,
  required double onHand,
  StockAction initial = StockAction.receive,
}) async {
  // Stock can only be entered while a manager has stock capture on.
  if (!await ensureCapture(context) || !context.mounted) return false;
  final changed = await showDialog<bool>(
    context: context,
    builder: (_) => _StockDialog(productId: productId, productName: productName, onHand: onHand, initial: initial),
  );
  return changed ?? false;
}

class _StockDialog extends ConsumerStatefulWidget {
  const _StockDialog({required this.productId, required this.productName, required this.onHand, required this.initial});

  final String productId;
  final String productName;
  final double onHand;
  final StockAction initial;

  @override
  ConsumerState<_StockDialog> createState() => _StockDialogState();
}

class _StockDialogState extends ConsumerState<_StockDialog> {
  late StockAction _action = widget.initial;
  final _qty = TextEditingController();
  final _note = TextEditingController();
  String _reason = _removeReasons.first;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _qty.addListener(() => setState(() => _error = null));
    _note.addListener(() => setState(() => _error = null));
  }

  @override
  void dispose() {
    _qty.dispose();
    _note.dispose();
    super.dispose();
  }

  double? get _entered => parseQty(_qty.text);

  /// On hand after saving, or null when the input is invalid.
  double? get _after {
    final q = _entered;
    if (q == null) return null;
    return switch (_action) {
      StockAction.receive => q > 0 ? widget.onHand + q : null,
      StockAction.count => q >= 0 ? q : null,
      StockAction.remove => q > 0 && q <= widget.onHand ? widget.onHand - q : null,
    };
  }

  String? get _problem {
    final q = _entered;
    if (_qty.text.trim().isEmpty) return null;
    if (q == null) return 'Enter a number with up to 3 decimals';
    return switch (_action) {
      StockAction.receive when q <= 0 => 'Enter a quantity above 0',
      StockAction.count when q < 0 => 'A count can’t be negative',
      StockAction.remove when q <= 0 => 'Enter a quantity above 0',
      StockAction.remove when q > widget.onHand => 'Only ${formatQty(widget.onHand)} on hand',
      StockAction.remove when _reason == 'Other' && _note.text.trim().isEmpty => 'Describe what happened in the note',
      _ => null,
    };
  }

  Future<void> _save() async {
    final q = _entered;
    if (q == null || _after == null) {
      setState(() => _error = _problem ?? 'Enter a quantity');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = ref.read(inventoryApiProvider);
    final note = _note.text.trim();
    try {
      switch (_action) {
        case StockAction.receive:
          await api.receive({widget.productId: q}, note: note);
        case StockAction.count:
          await api.adjust([
            StockAdjustment.counted(widget.productId, q),
          ], note: note.isEmpty ? 'Stock count' : 'Stock count · $note');
        case StockAction.remove:
          await api.adjust([
            StockAdjustment.delta(widget.productId, -q),
          ], note: note.isEmpty ? _reason : '$_reason · $note');
      }
      invalidateStock(ref);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final after = _after;
    final error = _error ?? _problem;
    final narrow = MediaQuery.sizeOf(context).width < 520;

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Update stock', style: theme.textTheme.titleLarge),
              const SizedBox(height: 2),
              Text(widget.productName, style: muted),
              const SizedBox(height: 20),
              SegmentedButton<StockAction>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: StockAction.receive,
                    label: const Text('Receive'),
                    icon: narrow ? null : const Icon(Icons.add_box_outlined),
                  ),
                  ButtonSegment(
                    value: StockAction.count,
                    label: const Text('Count'),
                    icon: narrow ? null : const Icon(Icons.fact_check_outlined),
                  ),
                  ButtonSegment(
                    value: StockAction.remove,
                    label: Text(narrow ? 'Damage' : 'Damage / loss'),
                    icon: narrow ? null : const Icon(Icons.report_outlined),
                  ),
                ],
                selected: {_action},
                onSelectionChanged: (s) => setState(() {
                  _action = s.first;
                  _error = null;
                }),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _qty,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  labelText: switch (_action) {
                    StockAction.receive => 'Quantity received',
                    StockAction.count => 'Counted on the shelf',
                    StockAction.remove => 'Quantity damaged or lost',
                  },
                ),
              ),
              if (_action == StockAction.remove) ...[
                const SizedBox(height: 16),
                Text('Reason', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final r in _removeReasons)
                      ChoiceChip(
                        label: Text(r),
                        selected: r == _reason,
                        onSelected: (_) => setState(() => _reason = r),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: _note,
                decoration: InputDecoration(
                  labelText: switch (_action) {
                    StockAction.receive => 'Supplier or invoice (optional)',
                    StockAction.remove when _reason == 'Other' => 'What happened? (required)',
                    _ => 'Note (optional)',
                  },
                ),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(10)),
                child: Row(
                  children: [
                    Text('On hand', style: muted),
                    const Spacer(),
                    Text(formatQty(widget.onHand), style: theme.textTheme.titleMedium),
                    if (after != null) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Icon(Icons.arrow_forward, size: 16, color: scheme.onSurfaceVariant),
                      ),
                      Text(
                        formatQty(after),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: after < widget.onHand ? scheme.error : scheme.primary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (error != null) ...[const SizedBox(height: 12), Text(error, style: TextStyle(color: scheme.error))],
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _busy || after == null ? null : _save,
                    child: _busy
                        ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(switch (_action) {
                            StockAction.receive => 'Receive',
                            StockAction.count => 'Save count',
                            StockAction.remove => 'Record loss',
                          }),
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
