# Inventory app

`apps/inventory_app`. Runs on Android, iOS, Windows and Web. It is used by stock clerks for products and stock,
and by owners/managers for the sales dashboard.

## Screens

| Route | Who | Status |
|---|---|---|
| `/login` | everyone | done (shared `LoginPage`) |
| `/dashboard` | owner, admin, manager. This is their home screen. | Today's sales vs yesterday, transactions, stock value (cost and retail), low stock; 14-day sales chart; top sellers; *Running out soon* forecast with suggested orders; catalog health. Refreshes every minute. |
| `/products` | everyone | Searchable catalog with stats; table on wide screens, list on phones |
| `/products/:id` | everyone (edits: catalog roles) | Prices, stock card (Receive / Count / Remove + recent movements), barcodes, details |
| `/products/new?barcode=`, `/products/:id/edit` | catalog roles | Create / edit form, incl. reorder level |
| `/stock` | everyone (updates: catalog roles) | On hand per product, filter All / Low / Out, quick update per row |
| `/stock/receive` | catalog roles | Receive a delivery: scan items (each scan adds one), edit quantities, save as one batch |
| `/stock/activity` | everyone | Everything recorded against stock (received, sold, damage & loss, counts), who recorded it and when |
| `/scan` | everyone. This is the home screen for other roles. | Scan, or type a barcode, SKU or part of a name → product card with on-hand, a list of matches, or *Add as a new product* (catalog roles) with its count and an optional made barcode. See [units-and-stock-taking.md](../units-and-stock-taking.md) |

## Layout
`AppShell` switches by width. At ≥ 900 px (PC, web, tablet) it shows a sidebar; on phones, a top bar and a bottom `NavigationBar`.
The dashboard is only shown to roles where `Role.canViewDashboard` is true.

## Structure
```
lib/
  main.dart          ProviderScope + MaterialApp.router
  router.dart        go_router, auth redirects, homeFor(role)
  features/
    shell/           AppShell (responsive navigation)
    dashboard/       DashboardPage
    products/        ProductsPage, ProductDetailPage, ProductFormPage, providers
    stock/           StockPage, ReceivePage, stock dialog, product stock card, providers
    scan/            ScanPage
  ui/                small app-specific helpers (formatting, stock pill)
```

## Low-stock alerts
For owners, admins and managers, `StockAlertListener` (in the shell) checks `GET /inventory/levels?status=low` every
30 seconds while the app is open:
- The first check after signing in summarises what's already low; later checks announce each product that newly drops
  to low, or from low to out (for example after POS sales).
- **Every platform:** an in-app snackbar with a *View* button (opens Stock filtered to low), and a count badge on the
  Stock menu item.
- **Android and iOS:** also a system notification (`flutter_local_notifications`, channel “Stock alerts”). Android asks
  for notification permission on the first alert.
- These are local notifications, raised while the app is running or recently backgrounded. Alerts while the app is fully
  closed need push messaging (Firebase Cloud Messaging), which needs a Firebase project; the `SystemNotifier`
  interface is where that plugs in.

## Damage and loss
*Damage / loss* (product page, stock list, or *Update stock* on a scan result) takes a quantity and a reason (Damaged,
Broken, Expired, Lost or stolen, Used in store, Other). *Other* requires a note. The reason is stored as the movement
note and shows in Activity.
