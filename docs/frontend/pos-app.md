# POS app

`apps/pos_app`. Runs on Android, iOS, Windows and Web. It is built for a till: a hardware scanner on a Windows PC, or the camera on a phone or tablet.

## Current state (phase 3)
- Sign in (shared `LoginPage`).
- **Sale screen:** scanning resolves the product through the API and adds it to the cart. Scanning the same item again increases its quantity. Use +/− to edit quantities.
- Totals use tax-**inclusive** shelf prices: `tax = total × rate / (1 + rate)`.
- *Checkout* is disabled until phase 5.

## Next
- **Phase 5:** checkout dialog (cash with change due, card, mobile money), `POST /sales`, receipt view, sale history.
- **Phase 6:** offline mode ([offline.md](offline.md)). The cart then resolves barcodes from the local catalog instead of the API.

## Structure
```
lib/
  main.dart
  router.dart
  features/sale/
    cart.dart        CartLine, CartController (Riverpod Notifier), totals
    sale_page.dart   scanning + cart UI
```
