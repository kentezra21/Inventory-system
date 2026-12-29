import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Quantities keep 3 decimals, as the server does.
double roundQty(double q) => (q * 1000).round() / 1000;

class CartLine {
  const CartLine({required this.product, required this.qty});

  final Product product;

  /// Whole pieces, or an amount of a measure (2.5 m) for products sold by one.
  final double qty;

  /// Price times quantity, rounded to the cent half away from zero: the
  /// same sum the server does, so offline receipts match what it records.
  int get lineTotalCents => (product.priceCents * qty).round();

  /// Tax included in the line, assuming tax-inclusive shelf prices.
  int get taxCents => (lineTotalCents * product.taxRateBp / (10000 + product.taxRateBp)).round();

  CartLine copyWith({double? qty}) => CartLine(product: product, qty: qty ?? this.qty);
}

final cartProvider = NotifierProvider<CartController, List<CartLine>>(CartController.new);

class CartController extends Notifier<List<CartLine>> {
  @override
  List<CartLine> build() => const [];

  /// Adds one piece, or [qty] of a product sold by a measure, merging with
  /// an existing line for the same product.
  void add(Product product, {double qty = 1}) {
    final i = state.indexWhere((l) => l.product.id == product.id);
    if (i == -1) {
      state = [...state, CartLine(product: product, qty: roundQty(qty))];
    } else {
      setQty(product.id, state[i].qty + qty);
    }
  }

  /// Changes a line's quantity; 0 or less takes the line out.
  void setQty(String productId, double qty) {
    final q = roundQty(qty);
    state = [
      for (final l in state)
        if (l.product.id != productId) l else if (q > 0) l.copyWith(qty: q),
    ];
  }

  void clear() => state = const [];
}

int cartTotalCents(List<CartLine> lines) => lines.fold(0, (sum, l) => sum + l.lineTotalCents);

int cartTaxCents(List<CartLine> lines) => lines.fold(0, (sum, l) => sum + l.taxCents);

/// Items for "3 items": pieces each count, a measured line (2.5 m) counts once.
int cartItemCount(List<CartLine> lines) =>
    lines.fold(0, (sum, l) => sum + (isMeasured(l.product.unit) ? 1 : l.qty.round()));

/// A sale's totals, worked out the way the server does: shelf prices include
/// tax, and a sale-level discount is spread over the lines by value (rounding
/// leftovers on the last line) before the tax in each is taken out.
class SaleTotals {
  const SaleTotals({required this.grossCents, required this.totalCents, required this.taxCents});

  factory SaleTotals.of(List<CartLine> lines, {int discountCents = 0}) {
    final gross = cartTotalCents(lines);
    var tax = 0, remaining = discountCents;
    for (final (i, l) in lines.indexed) {
      var share = 0;
      if (gross > 0) {
        if (i == lines.length - 1) {
          share = remaining;
        } else {
          share = (discountCents * l.lineTotalCents / gross).round();
          remaining -= share;
        }
      }
      final bp = l.product.taxRateBp;
      tax += ((l.lineTotalCents - share) * bp / (10000 + bp)).round();
    }
    return SaleTotals(grossCents: gross, totalCents: gross - discountCents, taxCents: tax);
  }

  final int grossCents;
  final int totalCents;
  final int taxCents;
}
