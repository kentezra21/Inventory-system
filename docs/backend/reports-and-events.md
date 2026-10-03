# Reports & live events (planned — phase 7)

Owner/manager/admin only.

## Reports
All take `from`, `to` (RFC 3339) and an optional `location_id`.

| Endpoint | Returns |
|---|---|
| `GET /api/v1/reports/summary` | revenue, sale count, average ticket, gross margin (revenue − cost) |
| `GET /api/v1/reports/sales-by-hour` | revenue and count per hour bucket |
| `GET /api/v1/reports/top-products?limit=` | best sellers by revenue and quantity |
| `GET /api/v1/reports/by-cashier` | revenue and count per cashier |
| `GET /api/v1/reports/low-stock` | products under their reorder level |

These are SQL aggregates over `sales` and `sale_items`, backed by the `(location_id, created_at)` indexes. Add a daily rollup table if volume needs it.

## Live event stream
`GET /api/v1/events/stream` — Server-Sent Events (`text/event-stream`).

```
event: sale.created
data: {"sale_id":"…","location_id":"…","cashier":"…","total_cents":23200,"created_at":"…"}

event: stock.low
data: {"product_id":"…","name":"Milk 500ml","qty":3}

event: sync.completed
data: {"device_id":"…","sales":12}
```

- A sale publishes an event after its transaction commits (online or synced from offline).
- An in-process hub fans events out to connected clients. Postgres `LISTEN/NOTIFY` on channel `sales_events` relays them between API replicas.
- The server sends a heartbeat comment every 25 s to keep proxies from closing the connection.
- Browsers can't set headers on `EventSource`, so the stream also accepts a short-lived `?token=` (a dedicated stream token, not the main access token).
