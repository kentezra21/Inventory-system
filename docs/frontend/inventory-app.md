# Inventory app

`apps/inventory_app`. Runs on Android, iOS, Windows and Web. It is used by stock clerks for products and stock,
and by owners/managers for the sales dashboard.

## Screens

| Route | Who | Status |
|---|---|---|
| `/login` | everyone | done (shared `LoginPage`) |
| `/dashboard` | owner, admin, manager. This is their home screen. | Catalog and stock health (low stock, missing barcodes, margins). Live sales → phase 7 ([dashboard.md](dashboard.md)) |
| `/products` | everyone | Searchable catalog with stats; table on wide screens, list on phones |
| `/products/:id` | everyone (edits: catalog roles) | Prices, stock card (Receive / Count / Remove + recent movements), barcodes, details |
| `/products/new?barcode=`, `/products/:id/edit` | catalog roles | Create / edit form, incl. reorder level |
| `/stock` | everyone (updates: catalog roles) | On hand per product, filter All / Low / Out, quick update per row |
| `/stock/receive` | catalog roles | Receive a delivery: scan items (each scan adds one), edit quantities, save as one batch |
| `/scan` | everyone. This is the home screen for other roles. | Scan → product card with on-hand, or *Create product* for unknown barcodes |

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
