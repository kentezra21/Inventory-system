# Reports & live events

Owner/manager/admin only.

## Reports
| Endpoint | Returns |
|---|---|
| `GET /api/v1/reports/daily?days=&utc_offset=` | revenue and sale count per day, grouped by the shop's clock |
| `GET /api/v1/reports/hourly?from=&to=&utc_offset=` | revenue and sale count per hour of day (24 rows, zero-filled) |
| `GET /api/v1/reports/by-cashier?from=&to=` | revenue, sales and items per cashier, biggest first |
| `GET /api/v1/reports/by-location?from=&to=` | the same per location |
| `GET /api/v1/reports/top-products?from=&to=&limit=` | best sellers by revenue and quantity |
| `GET /api/v1/reports/stock-value` | stock on hand at cost and at shelf price |
| `GET /api/v1/reports/forecast?days=&cover=` | sales rate, days left, stock-out date and suggested order per product |
| `GET /api/v1/sales/summary?from=&to=` | totals, discounts and takings by payment method (with cost for managers) |

**Filters.** Every sales report and `/sales/summary` also take `location_id` and `cashier_id` (managers only; a
cashier is always limited to their own sales). `utc_offset` is minutes east of UTC and decides where a day or hour
starts, so the dashboard sends the device's offset. Over a multi-day range, `hourly` sums each hour across the days,
which shows the shape of a typical day.

These are SQL aggregates over `sales` and `sale_items`, backed by the `(location_id, created_at)` and
`(cashier_id, created_at)` indexes. Add a daily rollup table if volume needs it.

## Live event stream
`GET /api/v1/events/stream` sends Server-Sent Events (`text/event-stream`).

```
retry: 3000
event: ready
data: {}

event: sale.created
data: {"sale_id":"…","receipt_no":1042,"location_id":"…","cashier_id":"…","cashier_name":"Till Two",
       "total_cents":23200,"item_count":3,"offline":false,"created_at":"…"}

event: stock.low
data: {"product_id":"…","name":"Milk 500ml","qty":3,"reorder_level":10,"status":"low"}

event: sync.completed
data: {"user_id":"…","created":12,"rejected":0}

: ping
```

| Event | Sent when |
|---|---|
| `ready` | first, on every connection. There is no replay, so after a reconnect clients re-fetch their figures. |
| `sale.created` | a sale is recorded, online or uploaded from an offline till (`offline: true`). Retries that return a duplicate send nothing. |
| `stock.low` | a sale or stock movement takes a product to its reorder level (`low`) or to zero (`out`). It fires once per drop, not on every sale while the product stays low. |
| `sync.completed` | a till has uploaded a batch of offline sales; counts are new and rejected sales |

- **Fan-out.** Publishers call `pg_notify('app_events', …)` after their transaction commits. Each API replica holds
  one connection that `LISTEN`s on the channel and passes events to an in-process hub, which writes them to its SSE
  clients. A single replica uses the same path. Publishing is best effort: a failure is logged and the request still
  succeeds, because clients re-fetch on reconnect and on a slow timer.
- **Heartbeat.** An idle stream sends a `: ping` comment every 25 s, so proxies keep it open and clients can spot a
  dead connection. The Flutter client gives up after 60 s of silence and reconnects.
- **Slow clients.** A client more than 64 events behind is disconnected. It reconnects and catches up by re-fetching.
- **Proxies.** The response sets `X-Accel-Buffering: no` for nginx. With Caddy, streaming works without extra
  config. The handler clears the server's read and write deadlines for the stream.

### Authentication
- Native apps send the usual `Authorization: Bearer <access token>`.
- Browsers' `EventSource` can't send headers. The web app calls `POST /api/v1/events/token` for a **stream token**:
  a JWT with audience `events` that is valid for one minute. It then opens `/events/stream?token=…`. Stream tokens
  only open the stream, and access tokens are refused in the URL, so a token that leaks into a proxy log is of
  little use.
- The token is checked only when the stream opens. When the connection drops, the web client fetches a new token
  instead of letting `EventSource` retry with the expired one.
