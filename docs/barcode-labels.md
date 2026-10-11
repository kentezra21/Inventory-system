# Opening stock, barcodes and labels

## Adding a product vs receiving stock

- **Add product** (Products → Add product) puts an item in the shop's list so the till can sell it. **Opening stock** on that form is how many you have right now. It is saved as received stock (note "Opening stock"), so it follows the same rules as Receive stock: stock capture must be on, and so on.
- **Receive stock** is for later deliveries of products that already exist.

## Generating barcodes (Pro: "Barcode labels")

For goods without a barcode (loose sugar, bakery, home-made items), **Generate** on the product form or the product page makes an EAN-13 starting with `20`. GS1 keeps 20–29 for codes used inside one shop, so a generated code never matches a manufacturer's barcode. The app checks that no other product uses it.

## Printing labels (Pro)

Product page → Barcodes → **Print labels**. Choose:

- **Sticker sheet**: A4 sheets on an ordinary printer: 24 (70 × 37 mm), 21 (70 × 42.3 mm), 40 (52.5 × 29.7 mm) or 65 (38.1 × 21.2 mm) per sheet. "Already used on the sheet" skips labels at the top of a partly used sheet.
- **Label printer**: thermal label rolls of 40 × 30, 50 × 25, 58 × 40 or 38 × 25 mm, one label per page. In the print window, choose the label printer and set its paper to the same size.

Each label shows the name (optional), the barcode with its digits, and the price (optional). Shop barcodes print as EAN-13, UPC-A or EAN-8 when their check digit is right; any other code prints as Code 128.

The code is in `packages/core/lib/src/barcode/ean.dart`, `printing/barcode_labels.dart` and `ui/barcode_labels_dialog.dart`.
