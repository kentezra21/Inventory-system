import 'package:flutter/material.dart';

import '../models/sale.dart';
import 'escpos.dart' show toPrintable;
import 'receipt_layout.dart';

/// A receipt as it comes out of a thermal printer: dark text on a white
/// paper strip, in a fixed-width font, [columns] characters wide.
class ReceiptPaperPreview extends StatelessWidget {
  const ReceiptPaperPreview({super.key, required this.lines, required this.columns});

  final List<ReceiptLine> lines;
  final int columns;

  @override
  Widget build(BuildContext context) {
    const size = 12.0;
    const ink = Color(0xFF1F1F1F);
    TextStyle style(ReceiptLine l) => TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['Courier New', 'Courier', 'Menlo', 'Consolas'],
      fontSize: l.large ? size * 2 : size,
      height: 1.25,
      fontWeight: l.bold ? FontWeight.w700 : FontWeight.w400,
      color: ink,
    );
    // One character is about 0.6 of the font size wide in these fonts.
    final width = columns * size * 0.6 + 2;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.topCenter,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(4),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, 3))],
        ),
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final l in lines)
                Text(
                  l.text.isEmpty ? ' ' : toPrintable(l.text),
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  textAlign: switch (l.align) {
                    ReceiptAlign.left => TextAlign.left,
                    ReceiptAlign.center => TextAlign.center,
                    ReceiptAlign.right => TextAlign.right,
                  },
                  style: style(l),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A made-up sale for previewing receipt settings.
Sale sampleReceiptSale() => Sale(
  id: 'sample',
  clientSaleId: 'sample',
  receiptNo: 1024,
  locationId: '',
  cashierId: '',
  cashierName: 'Grace W.',
  subtotalCents: 0,
  taxCents: 2552,
  discountCents: 0,
  totalCents: 24500,
  status: 'completed',
  needsReview: false,
  createdAt: DateTime.now(),
  itemCount: 3,
  changeCents: 500,
  items: const [
    SaleItem(productId: 'a', name: 'Sugar 1kg', qty: 1, unitPriceCents: 18500, taxRateBp: 1600, lineTotalCents: 18500),
    SaleItem(
      productId: 'b',
      name: 'Fresh milk 500ml',
      qty: 2,
      unitPriceCents: 3000,
      taxRateBp: 0,
      lineTotalCents: 6000,
    ),
  ],
  payments: const [Payment(method: PaymentMethod.cash, amountCents: 24500)],
);
