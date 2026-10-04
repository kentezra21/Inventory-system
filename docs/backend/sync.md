# Offline sync

The POS keeps selling without a network and syncs when it comes back. The server side lives in
`backend/internal/offline` (handlers) with the queries in `internal/products/sync.go` and `internal/sales`. The app
side is described in [../frontend/offline.md](../frontend/offline.md).

All three endpoints are open to the selling roles: owner, admin, manager and cashier.

## Pull: catalog
`GET /api/v1/sync/catalog?since=<cursor>&limit=500`

```json
{"items": [{"id": "…", "name": "Milk 500ml", "price_cents": 6500, "barcodes": ["…"], "stock_qty": 34, "deleted": false, …}],
 "next_cursor": "MjAyNi0xMC0wNFQxNTo0ODowNy40ODE3MDVafDdhM2Fm…", "has_more": false}
```

- Returns products whose `updated_at` is after the cursor, oldest first, ordered by `(updated_at, id)` so ties never
  split a page. Barcode changes bump the product's `updated_at` (a trigger), so they come through too.
- Products deleted since the cursor come back once with `deleted: true`. A first sync (no `since`) leaves them out.
- The client loops until `has_more` is false and stores `next_cursor`. The cursor is opaque (base64 of
  `updated_at|id`); a malformed one is a 400.
- **Settle delay.** `updated_at` is set to the writing transaction's *start* time. A slow write can commit after a
  later one, carrying an older timestamp than rows already handed out. The feed therefore only serves rows at least
  5 seconds old (`settleDelay`), so the cursor never moves past a write that is still committing. A change takes up to
  5 seconds plus the sync interval to reach a till.
- `limit` is 1–1000.

## Pull: stock
`GET /api/v1/sync/stock` → `{"items": [{"product_id": "…", "qty": 34}]}`

On-hand quantity per stock-tracked product, summed across locations. Stock movements don't touch `products.updated_at`,
so tills refresh their counts from here after each catalog pull.

## Push: sales
`POST /api/v1/sync/sales`

```json
{"sales": [{
  "client_sale_id": "7b0e…", "cashier_id": "…", "created_at": "2026-10-04T08:00:00Z", "discount_cents": 0,
  "items": [{"product_id": "…", "qty": 2, "unit_price_cents": 120, "tax_rate_bp": 0, "name": "Cola"}],
  "payments": [{"method": "cash", "amount_cents": 500}]
}]}
```
→
```json
{"results": [
  {"client_sale_id": "7b0e…", "status": "created", "sale": {"receipt_no": 2, "total_cents": 240, "change_cents": 260, …}},
  {"client_sale_id": "91c2…", "status": "rejected", "error": "product … not found"}
]}
```

- Up to 50 sales per request. Each is recorded in **its own transaction**, the same way as `POST /sales`: sale rows,
  payments and negative `sale` stock movements together.
- **Idempotent.** `client_sale_id` is unique. A sale already recorded comes back as `duplicate` with the stored sale, so
  a batch can be retried as is.
- **Offline sales are accepted.** Unlike `POST /sales`, the sale has already happened:
  - Lines keep the `unit_price_cents`, `tax_rate_bp` and `name` they were sold at. Missing values fall back to the
    catalog.
  - Products deactivated or soft-deleted since are accepted.
  - Payments that don't add up (short, or non-cash over the total) are recorded as paid and the sale is flagged
    `needs_review`.
  - Stock may go negative; the sale is flagged `needs_review` too.
  - `created_at` keeps the time of sale; times more than 5 minutes in the future are replaced with now.
- **Rejected** sales carry a reason: the request is malformed, the product never existed, the discount is larger than
  the sale, or the cashier or location is unknown. The rest of the batch still goes through. A rejected sale will never
  be accepted as sent; the till keeps it for a manager to look at.
- **Cashier.** `cashier_id` attributes the sale to whoever rang it up; it defaults to the caller. Only owners, admins
  and managers may upload another cashier's sales. A cashier who tries is rejected for that sale.
- A database error fails the whole request with 500. Sales already recorded come back as duplicates on retry.

## Conflict rules
- The server is authoritative for the catalog. Terminals never edit products.
- Offline sales are always recorded unless they are impossible. Price differences are recorded as sold.
