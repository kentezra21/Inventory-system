# Offline POS (planned — phase 6)

The POS keeps selling when the network drops, and syncs when it returns. The server side is described in [../backend/sync.md](../backend/sync.md).

## Local database
`drift`: SQLite on Android, iOS and Windows, and SQLite-WASM on Web.

| Table | Purpose |
|---|---|
| `products`, `barcodes` | Local copy of the catalog, used to resolve scans offline |
| `sync_state` | The catalog cursor and the last sync time |
| `outbox_sales` | Completed sales not yet uploaded: `client_sale_id`, JSON payload, attempts, last error |

## Flow
- **Scan:** resolve from the local `barcodes` table first, then fall back to the API when online.
- **Checkout:** write the sale to `outbox_sales` in one local transaction, print or show the receipt, clear the cart. The sale is final for the cashier at this point.
- **Sync worker:** runs on start, on reconnect (`connectivity_plus`), and on a timer. It pushes outbox batches, then pulls catalog deltas. Failures retry with exponential backoff.
- **UI:** an app-bar badge shows online/offline status and the number of pending sales.

## Guarantees
- A sale is never lost once checkout completes locally.
- Retries never create duplicates, because the server dedupes on `client_sale_id`.
- Prices are fixed at the time of sale (snapshot on the line).
