# Barcode scanning

Both apps use the same scanning code from `packages/core/lib/src/barcode/`. Every scan ends up as a
`String` that goes to `ProductsApi.byBarcode()` → `GET /products/by-barcode/{code}`.

## Input methods

| Method | Platforms | How |
|---|---|---|
| **Hardware scanner (keyboard wedge)** | all, the main path on Windows | USB, or Bluetooth in HID mode. The scanner "types" the code fast and presses Enter. `KeyboardWedgeListener` catches it anywhere on the screen. |
| **Camera** | Android, iOS, Web | `mobile_scanner`. The camera button appears in `BarcodeInput` only where supported. |
| **Typing** | all | Type into the field and press Enter |

`BarcodeInput` combines all three. Wrap a screen body with it:

```dart
BarcodeInput(
  onBarcode: (code) async {
    final product = await ref.read(productsApiProvider).byBarcode(code);
    if (product != null) ref.read(cartProvider.notifier).add(product);
  },
  child: CartList(),
)
```

## How the keyboard-wedge detection works
`WedgeBuffer` collects characters and starts over when keys arrive more than 60 ms apart (human typing). On Enter, a buffer of at least 4 characters counts as a scan. When a text field has focus, the listener stands aside and the field gets the input, so nothing is entered twice.

## Normalization
`normalizeBarcode` (Dart) and `NormalizeBarcode` (Go) apply the same rules. They trim surrounding whitespace and control characters, and reject empty values, values over 64 characters, or values with spaces inside. Both apps therefore send exactly what the database stores.

## Scanner setup tips
- Configure the scanner to send **Enter** as the suffix. This is the default on most models.
- Use a keyboard layout that matches the OS layout, or digits may come through as symbols.
- For Bluetooth scanners use **HID** mode, not SPP/serial.
- Android camera scanning needs the `CAMERA` permission (already in the manifests). iOS needs `NSCameraUsageDescription` (already in `Info.plist`).

## Linking between apps
- **Inventory app:** scan → if found, show the product. If unknown, offer *Create product* with the barcode pre-filled.
- **POS app:** scan → if found, add it to the cart. If unknown, show "Unknown barcode".
- One product can have several barcodes (e.g. EAN-13 and an internal code). A barcode can belong to only one product: the API returns 409 otherwise.
