# POS app

`apps/pos_app`. Runs on Android, iOS, Windows and Web. It is built for a till: a hardware scanner on a Windows PC, or the camera on a phone or tablet.

## Features (phases 5–6)
- Sign in (shared `LoginPage`).
- **One input for everything:** a hardware scanner anywhere on screen, the camera, or typing. Enter looks the text up as
  a barcode first; if it isn't one, it searches names (names *starting* with the text come first). A single match is
  added to the sale; several open the product search.
- **Product grid** (wide screens) or an *Add item* sheet (phones), with a stock badge per product (“12 left”, amber when
  low, red when out). Stock goes down as the till sells.
- **Works offline** ([offline.md](offline.md)). Scans, search and the grid read the till's local copy of the catalog.
  Each sale is saved on the till first, then uploaded. With no connection it waits in an outbox and uploads later. The
  top bar shows *Online*, *Offline · N to send* or refused sales; tap it for details and *Sync now*.
- **Cart:** quantity steppers; each line shows what will be left after the sale. Products sold by a measure (m, kg, L…)
  ask *How much?* when added, and their line shows the amount ("2.35 m"), tap to change it. See
  [units-and-stock-taking.md](../units-and-stock-taking.md).
- **Checkout:** discount as a percentage or an amount, payment by cash (cash received, quick amounts, change due), card or
  mobile money (optional reference). Each sale gets a `client_sale_id` when checkout opens, so uploading it again can
  never record it twice.
- **Receipt** after each sale: lines, discount, tax, payment, change, and any items now running low. A sale not uploaded
  yet shows *not uploaded yet* instead of a receipt number.
- **End of day** (`/today`, the receipt button in the top bar): total takings, number of sales, items sold, discounts,
  takings by payment method and every sale (tap to reopen its receipt). Step back through previous days. Cashiers see
  their own sales; managers see all tills. Sales still waiting to upload are noted, since they aren't in the totals.

## Structure
```
lib/
  main.dart
  router.dart
  data/
    local_db.dart         drift database: catalog copy, barcodes, sync state, sales outbox
    sync.dart             SyncController: upload outbox, pull catalog + stock, backoff; connectivity
  features/sync/
    sync_indicator.dart   top-bar online/offline badge and sync details sheet
  features/sale/
    cart.dart             CartLine, CartController (Riverpod Notifier), SaleTotals (matches the server)
    catalog.dart          product grid + search from the local catalog, stock badges
    sale_page.dart        scanning, name search, cart, order panel
    checkout_dialog.dart  discount, payment, change; saves to the outbox, then uploads
    receipt_view.dart     receipt dialog
  features/today/
    today_page.dart       end-of-day summary and sales list
```
