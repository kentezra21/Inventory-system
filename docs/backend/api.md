# API

The full contract is [`backend/api/openapi.yaml`](../../backend/api/openapi.yaml). It is served with Redoc at
`http://localhost:8080/docs` in development.

## Conventions
- Base path: `/api/v1`. JSON in and out, snake_case fields.
- Auth: `Authorization: Bearer <access_token>` on everything except `/auth/login` and `/auth/refresh`.
- Money: integer minor units (`price_cents`). Tax: basis points (`tax_rate_bp`, `1600` = 16%).
- Errors: `{"error": {"code": "<code>", "message": "<human text>"}}`. Codes: `bad_request` 400, `unauthorized` 401, `forbidden` 403, `not_found` 404, `conflict` 409, `internal` 500.
- Unknown JSON fields are rejected (400). This catches typos early.

## Endpoints (implemented)

| Method & path | Roles | Purpose |
|---|---|---|
| `GET /healthz` | public | Liveness + DB ping |
| `POST /api/v1/auth/login` | public | Email + password → tokens |
| `POST /api/v1/auth/refresh` | public | Rotate refresh token → new tokens |
| `GET /api/v1/me` | any | Current user |
| `GET/PUT /api/v1/inventory/capture-mode` | any / managers | Stock capture on or off ([pro-features.md](../pro-features.md)) |
| `GET /api/v1/reports/staff`, `/reports/customers`, `/reports/products`, `/reports/products/{id}/deliveries`, `/inventory/expiring` | owner, admin, manager (Pro) | Staff, customers, product pace and sell-through, expiring stock |
| `POST /api/v1/sales/{id}/copies`, `GET /api/v1/sales/{id}/copies` | selling roles / managers (Pro) | Receipt copies, logged for auditing |
| `GET /api/v1/license` | any | The shop's plan and billing, and whether this device may scan ([plans.md](../plans.md)) |
| `GET/POST /api/v1/devices`, `DELETE /api/v1/devices/{id}` | owner, admin, manager | Devices allowed to scan and enter stock |
| `POST /api/v1/telemetry` | any | App usage ping and error reports, forwarded to the developer console ([console.md](../console.md)) |
| `GET /api/v1/products?q=&limit=&offset=` | any | List/search (name contains, exact SKU, exact barcode) |
| `GET /api/v1/products/by-barcode/{code}` | any | **Resolve a scan** (404 if unknown) |
| `GET /api/v1/products/{id}` | any | Get one |
| `POST /api/v1/products` | owner, admin, manager, stock_clerk | Create, with optional `barcodes` and `unit` (`pcs` default; `m`, `cm`, `mm`, `kg`, `g`, `l`, `ml`) |
| `PATCH /api/v1/products/{id}` | owner, admin, manager, stock_clerk | Partial update |
| `POST /api/v1/products/{id}/barcodes` | owner, admin, manager, stock_clerk | Assign a barcode (409 if it belongs to another product) |
| `DELETE /api/v1/products/{id}/barcodes/{code}` | owner, admin, manager, stock_clerk | Remove a barcode |
| `GET /api/v1/locations` | any | Active locations; the first is the default for stock operations |
| `GET /api/v1/inventory/levels?q=&status=low\|out&location_id=` | any | On-hand per product, plus `summary` counts (tracked / low / out) |
| `GET /api/v1/inventory/movements?product_id=&limit=` | any | Ledger history, newest first, with `qty_after` running totals |
| `POST /api/v1/inventory/movements` | owner, admin, manager, stock_clerk | Receive or adjust stock for many products **atomically** |

| `POST /api/v1/sales` | owner, admin, manager, cashier | Record a sale (idempotent on `client_sale_id`); deducts stock |
| `GET /api/v1/sales?from=&to=&location_id=&limit=` | selling roles | Sale headers, newest first. Cashiers see only their own. |
| `GET /api/v1/sales/summary?from=&to=&location_id=` | selling roles | End-of-day totals, discounts, takings by payment method (cost for managers) |
| `GET /api/v1/sales/{id}` | selling roles | One sale with lines and payments (a receipt) |
| `GET /api/v1/sync/catalog?since=&limit=` | selling roles | Catalog change feed for tills, with a cursor ([sync.md](sync.md)) |
| `GET /api/v1/sync/stock` | selling roles | On-hand per tracked product |
| `POST /api/v1/sync/sales` | selling roles | Upload up to 50 sales made at a till; per-sale `created` / `duplicate` / `rejected` |
| `GET /api/v1/reports/daily?days=&utc_offset=` | owner, admin, manager | Revenue per day, grouped by the shop's clock |
| `GET /api/v1/reports/hourly?from=&to=&utc_offset=` | owner, admin, manager | Revenue per hour of day |
| `GET /api/v1/reports/by-cashier?from=&to=` | owner, admin, manager | Revenue per cashier |
| `GET /api/v1/reports/by-location?from=&to=` | owner, admin, manager | Revenue per location |
| `GET /api/v1/reports/top-products?from=&to=&limit=` | owner, admin, manager | Best sellers by revenue |
| `GET /api/v1/reports/stock-value` | owner, admin, manager | Stock on hand valued at cost and at shelf price |
| `GET /api/v1/reports/forecast?days=&cover=` | owner, admin, manager | Sales rate, days of stock left, stock-out date and suggested order per product |
| `GET /api/v1/events/stream` | owner, admin, manager | Live events over SSE: `sale.created`, `stock.low`, `sync.completed` ([reports-and-events.md](reports-and-events.md)) |
| `POST /api/v1/events/token` | owner, admin, manager | One-minute stream token for browsers: `GET /events/stream?token=…` |

Product search puts names that **start with** the text first, so typing the first few letters finds a product.

### Recording a sale
```json
{"client_sale_id": "7b0e…", "discount_cents": 7100,
 "items": [{"product_id": "…", "qty": 2}],
 "payments": [{"method": "cash", "amount_cents": 100000}]}
```
Prices come from the catalog (tax-inclusive). The discount is spread over the lines by value and tax is worked out on
what was paid. Only cash may exceed the total; the response carries `change_cents`, the receipt number and `stock_after`.
Stock may go below zero (the goods were on the counter); such sales are flagged `needs_review`.

Products also carry `reorder_level` (low at or below it; `0` = off) and `stock_qty` (on hand across locations).

### Recording stock
```json
{"type": "receive", "note": "PO-1042", "items": [{"product_id": "…", "quantity": 24}]}
{"type": "adjust",  "note": "Damaged", "items": [{"product_id": "…", "delta": -2}]}
{"type": "adjust",  "note": "Stock count", "items": [{"product_id": "…", "counted": 45}]}
```
`receive` takes `quantity` > 0. `adjust` takes exactly one of `delta` (non-zero) or `counted` (the shelf count; the
server works out the delta, and records a zero-delta row when it matches). Quantities allow 3 decimals. A batch that
would leave any product below zero, or touches a product that doesn't track stock, is rejected as a whole (400).

Every sales list and report also takes `location_id` and (for managers) `cashier_id`; see
[reports-and-events.md](reports-and-events.md).

## Try it

```bash
TOKEN=$(curl -s localhost:8080/api/v1/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"owner@example.com","password":"change-me-owner-password"}' | jq -r .access_token)

curl -s localhost:8080/api/v1/products -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"sku":"MILK-500","name":"Milk 500ml","price_cents":6500,"tax_rate_bp":1600,"barcodes":["5901234123457"]}'

curl -s localhost:8080/api/v1/products/by-barcode/5901234123457 -H "Authorization: Bearer $TOKEN"
```
