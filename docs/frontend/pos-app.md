# POS app

`apps/pos_app`. Runs on Android, iOS, Windows and Web. It is built for a till: a hardware scanner on a Windows PC, or the camera on a phone or tablet.

## Features (phase 5)
- Sign in (shared `LoginPage`).
- **One input for everything:** a hardware scanner anywhere on screen, the camera, or typing. Enter looks the text up as
  a barcode first; if it isn't one, it searches names (names *starting* with the text come first). A single match is
  added to the sale; several open the product search.
- **Product grid** (wide screens) or an *Add item* sheet (phones), with a stock badge per product (“12 left”, amber when
  low, red when out). Stock refreshes after every sale, so the cashier sees quantities go down.
- **Cart:** quantity steppers; each line shows what will be left after the sale.
- **Checkout:** discount as a percentage or an amount, payment by cash (cash received, quick amounts, change due), card or
  mobile money (optional reference). The sale is sent with a `client_sale_id` generated when checkout opens, so retrying
  after a network error can never charge twice.
- **Receipt** after each sale: lines, discount, tax, payment, change, and any items now running low.
- **End of day** (`/today`, the receipt button in the top bar): total takings, number of sales, items sold, discounts,
  takings by payment method and every sale (tap to reopen its receipt). Step back through previous days. Cashiers see
  their own sales; managers see all tills.

## Next
- **Phase 6:** offline mode ([offline.md](offline.md)). The cart then resolves barcodes from the local catalog and sales
  queue in an outbox.

## Structure
```
lib/
  main.dart
  router.dart
  features/sale/
    cart.dart             CartLine, CartController (Riverpod Notifier), totals
    catalog.dart          product grid + search, stock badges
    sale_page.dart        scanning, name search, cart, order panel
    checkout_dialog.dart  discount, payment, change, POST /sales
    receipt_view.dart     receipt dialog
  features/today/
    today_page.dart       end-of-day summary and sales list
```
