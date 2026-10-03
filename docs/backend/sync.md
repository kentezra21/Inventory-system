# Offline sync (planned — phase 6)

The POS keeps working without a network. It syncs in two directions.

## Pull: catalog
`GET /api/v1/sync/catalog?since=<cursor>`
- Returns products (with barcodes, prices, tax) whose `updated_at` is later than the cursor. This includes soft-deleted rows, so terminals remove them too.
- Response: `{ "items": [...], "next_cursor": "<opaque>", "has_more": bool }`. The client loops until `has_more` is false and stores the cursor locally.
- Triggered on app start, on reconnect, and every few minutes.

## Push: sales
`POST /api/v1/sync/sales` with `{ "sales": [ { "client_sale_id": "<uuid>", "created_at": "...", "items": [...], "payments": [...] } ] }`
- Each sale is inserted in its own transaction, with stock movements of type `sale`.
- `client_sale_id` is unique. A duplicate is treated as already synced and returns success, so retries are safe.
- The server recomputes totals from the lines. If stock goes negative, the sale is still accepted and flagged `needs_review = true` for the Inventory app.
- Response lists the result per `client_sale_id` (`created`, `duplicate`, `rejected` + reason).

## Conflict rules
- The server is authoritative for the catalog. Terminals never edit products.
- Offline sales are always accepted. Price differences are recorded as sold (the line keeps its snapshot price).
