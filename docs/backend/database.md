# Database

PostgreSQL 17. The schema lives in [`backend/migrations/`](../../backend/migrations/) and is applied automatically when the API starts.

## Tables

| Table | Purpose |
|---|---|
| `users` | Accounts. `role` is one of `owner, admin, manager, stock_clerk, cashier`. Emails are unique case-insensitively. |
| `refresh_tokens` | SHA-256 hashes of refresh tokens; single-use (`revoked_at`) |
| `locations` | Stores and warehouses. Seeded with **Main Store**. |
| `devices` | Registered POS terminals |
| `categories` | Product categories (soft delete) |
| `products` | Catalog. `price_cents`, `cost_cents`, `tax_rate_bp`, `track_stock`, `reorder_level` (low-stock threshold, 0 = off), `active`, soft delete via `deleted_at`. |
| `product_barcodes` | `barcode` (PK) → `product_id`. **The link between the Inventory and POS scans.** |
| `stock_levels` | Current quantity per (product, location). Only changed together with a `stock_movements` row, in one transaction (row locked `FOR UPDATE`). |
| `stock_movements` | Append-only ledger: `receive`, `sale`, `adjust`, `transfer_in`, `transfer_out`, `return` |
| `sales` | Sale header; `client_sale_id` is unique (idempotency); `receipt_no` (identity); `discount_cents`; `needs_review` flags oversold sales |
| `sale_items` | Lines with name/price/cost/tax snapshots taken at the time of sale |
| `payments` | `cash`, `card`, `mobile`, `other` |

## Conventions
- Primary keys are UUIDs (`gen_random_uuid()`).
- Money is `bigint` cents. Quantities are `numeric(14,3)`, so weighed goods are possible later.
- `updated_at` is maintained by triggers. Adding or removing a barcode also bumps the product's `updated_at`, so the POS catalog sync picks it up.
- Catalog rows are soft-deleted (`deleted_at`) so deletions also sync to offline POS terminals.
- Reporting indexes: `sales (location_id, created_at)`, `sales (cashier_id, created_at)`, `sale_items (product_id)`.

## Inspecting
`docker compose --profile tools up adminer` → http://localhost:8081 (System: PostgreSQL, Server: `db`).
Or: `docker compose exec db psql -U inventory inventory`.
