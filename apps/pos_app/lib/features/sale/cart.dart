import 'package:core/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class CartLine {
  const CartLine({required this.product, required this.qty});

  final Product product;
  final int qty;

  int get lineTotalCents => product.priceCents * qty;

  /// Tax included in the line, assuming tax-inclusive shelf prices.
  int get taxCents => (lineTotalCents * product.taxRateBp / (10000 + product.taxRateBp)).round();

  CartLine copyWith({int? qty}) => CartLine(product: product, qty: qty ?? this.qty);
}

final cartProvider = NotifierProvider<CartController, List<CartLine>>(CartController.new);

class CartController extends Notifier<List<CartLine>> {
  @override
  List<CartLine> build() => const [];

  /// Adds one unit, merging with an existing line for the same product.
  void add(Product product) {
    final i = state.indexWhere((l) => l.product.id == product.id);
    if (i == -1) {
      state = [...state, CartLine(product: product, qty: 1)];
    } else {
      setQty(product.id, state[i].qty + 1);
    }
  }

  void setQty(String productId, int qty) {
    state = [
      for (final l in state)
        if (l.product.id != productId) l else if (qty > 0) l.copyWith(qty: qty),
    ];
  }

  void clear() => state = const [];
}

int cartTotalCents(List<CartLine> lines) => lines.fold(0, (sum, l) => sum + l.lineTotalCents);

int cartTaxCents(List<CartLine> lines) => lines.fold(0, (sum, l) => sum + l.taxCents);

int cartItemCount(List<CartLine> lines) => lines.fold(0, (sum, l) => sum + l.qty);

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
