# Architecture

```
 ┌──────────────────────┐    ┌──────────────────────┐
 │ Inventory app        │    │ POS app              │
 │ products, stock,     │    │ scan → cart → sale   │
 │ dashboard (owner/mgr)│    │ offline queue (drift)│
 └──────────┬───────────┘    └──────────┬───────────┘
            │  packages/core: models, ApiClient, auth, barcode
            └──────────────┬────────────┘
                           │ HTTPS + JSON, JWT  (+ SSE for the dashboard)
                 ┌─────────▼─────────┐
                 │  Go API (Docker)  │
                 └─────────┬─────────┘
                 ┌─────────▼─────────┐
                 │ PostgreSQL        │
                 └───────────────────┘
```

## Repository layout

| Path | What |
|---|---|
| `backend/` | Go API: `cmd/api` entrypoint, `internal/*` packages, `migrations/`, `api/openapi.yaml` |
| `packages/core/` | Dart package shared by both apps |
| `apps/inventory_app/` | Inventory + dashboard Flutter app |
| `apps/pos_app/` | POS Flutter app |
| `docker-compose.yml` | Local Postgres + API (+ Adminer with `--profile tools`) |
| `pubspec.yaml` | Dart pub workspace root: one `flutter pub get` for all packages |

## Key decisions

- **Barcode → product link.** `product_barcodes.barcode` is the primary key, so a barcode belongs to exactly one product. A product can have many barcodes. Both apps resolve scans through `GET /products/by-barcode/{code}`.
- **Stock is a ledger.** Every change is a `stock_movements` row; `stock_levels` is updated in the same transaction. A sale writes sale rows and negative movements atomically.
- **Money is integer cents.** Tax rates are basis points (`1600` = 16%). There are no floats anywhere on the money path.
- **Offline POS is idempotent.** The POS generates `client_sale_id` (UUID). The server's unique constraint makes retried uploads safe.
- **Live dashboard uses Server-Sent Events.** Push is one-way, works over plain HTTP and reconnects automatically. Postgres `LISTEN/NOTIFY` fans events out across API replicas.
- **Roles:** `owner`, `admin`, `manager`, `stock_clerk`, `cashier` (see [backend/auth.md](backend/auth.md)).

### Deviations from the initial plan
- **pgx with hand-written SQL instead of sqlc.** sqlc needs cgo on Windows. The queries are few and live next to each store. sqlc can be added later via its Docker image.
- **`json_serializable` without freezed.** freezed only resolved to a 4.0 prerelease with the current SDK. The models are small immutable classes.
- **Plain Riverpod 3 providers, not `riverpod_generator`.** This means less codegen. Switching later is mechanical.

## Roadmap

| Phase | Scope | Status |
|---|---|---|
| 1 | Monorepo, pub workspace | done |
| 2 | Go API skeleton: config, migrations, auth, products + barcodes, Docker | done |
| 3 | `core` package: models, ApiClient with token refresh, auth, `BarcodeInput` | done |
| 4 | Inventory MVP: product list/search/edit, receive & adjust stock, stock levels | done |
| 5 | POS online: checkout with discounts, payments, receipts, end-of-day, `POST /sales` | done |
| 6 | POS offline: drift DB, catalog delta sync, sales outbox, `/sync/*` | done |
| 7 | Dashboard: `/reports/*`, SSE `/events/stream`, dashboard UI | done: reports (daily, hourly, by cashier, by location, top products, stock value, forecast), period and location filters, SSE live feed and event-driven low-stock alerts. FCM push (app closed) waits on a Firebase project |
| 8 | Dukaflow Console: control plane, heartbeats, uptime and outages, usage, app error reports, phone alerts, console app ([console.md](console.md)) | done |
| 9 | Plans and licensing: Basic and Pro, per-client feature switches, device limits, due date with 7-day grace then lock ([plans.md](plans.md)) | done |
| 10 | Pro features: performance charts with drill-down, product velocity and time to sell, expiry tracking, receipt archive, VAT on receipts, manager-only stock capture mode | done ([pro-features.md](pro-features.md)) |
