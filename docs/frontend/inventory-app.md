# Inventory app

`apps/inventory_app`. Runs on Android, iOS, Windows and Web. It is used by stock clerks for products and stock,
and by owners/managers for the sales dashboard.

## Screens

| Route | Who | Status |
|---|---|---|
| `/login` | everyone | done (shared `LoginPage`) |
| `/dashboard` | owner, admin, manager. This is their home screen. | placeholder → phase 7 ([dashboard.md](dashboard.md)) |
| `/scan` | everyone. This is the home screen for other roles. | done: scan → product card, or *Create product* for unknown barcodes |
| `/products/new?barcode=` | catalog roles | done: SKU, name, price, cost, tax %, barcode |
| product list / search / edit, receive & adjust stock, stock levels | catalog roles | phase 4 |

## Layout
`AppShell` switches by width. At ≥ 720 px (PC, web, tablet) it shows a side `NavigationRail`; on phones, a bottom `NavigationBar`.
The dashboard is only shown to roles where `Role.canViewDashboard` is true.

## Structure
```
lib/
  main.dart          ProviderScope + MaterialApp.router
  router.dart        go_router, auth redirects, homeFor(role)
  features/
    shell/           AppShell (responsive navigation)
    scan/            ScanPage
    products/        CreateProductPage
    dashboard/       DashboardPage
```
