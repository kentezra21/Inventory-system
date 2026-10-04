import 'package:core/core.dart';
import 'package:flutter/material.dart';

/// "In stock" / "Low" / "Out" pill for a stock status.
class StockPill extends StatelessWidget {
  const StockPill(this.status, {super.key});

  final StockStatus status;

  @override
  Widget build(BuildContext context) => switch (status) {
    StockStatus.inStock => const StatusPill('In stock', tone: PillTone.success),
    StockStatus.low => const StatusPill('Low', tone: PillTone.warning),
    StockStatus.out => const StatusPill('Out of stock', tone: PillTone.danger),
  };
}

/// Text colour for an on-hand quantity: red when out, amber when low.
Color? stockColor(BuildContext context, StockStatus status) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (status) {
    StockStatus.out => Theme.of(context).colorScheme.error,
    StockStatus.low => dark ? const Color(0xFFFEC84B) : const Color(0xFFB54708),
    StockStatus.inStock => null,
  };
}
