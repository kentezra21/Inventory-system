# Offline POS

The POS keeps selling when the network drops, and syncs when it returns. The server side is described in
[../backend/sync.md](../backend/sync.md).

## Local database
`drift` (`apps/pos_app/lib/data/local_db.dart`, generated `local_db.g.dart`). It uses SQLite on Android, iOS and
Windows, and SQLite compiled to WebAssembly on the web. The database is `pos` (`pos_demo` in demo mode).

| Table | Purpose |
|---|---|
| `local_products` | The catalog: each product's API JSON, plus a lowercased name and SKU for search, `active`, and the on-hand count |
| `local_barcodes` | Barcode → product, to resolve scans offline |
| `sync_state` | Key/value: the catalog cursor and the last sync time |
| `outbox_sales` | Completed sales not yet recorded by the server: `client_sale_id`, cashier, the `SaleDraft` JSON, total, attempts, last error, `rejected` |

After changing a table, regenerate with `dart run build_runner build` in `apps/pos_app`, and bump `schemaVersion` with
a migration.

### Web
The web build needs `web/sqlite3.wasm` and `web/drift_worker.js`, which are checked in. Their versions must match the
`sqlite3` and `drift` packages in `pubspec.lock`. After upgrading either package, download the matching files:
- `https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-<version>/sqlite3.wasm`
- `https://github.com/simolus3/drift/releases/download/drift-<version>/drift_worker.js`

## Flow
- **Scan / search:** always from the local catalog, including the product grid, the name search and the stock badges.
  An unknown barcode is looked up online in case the product was added since the last sync; if it's found, it is saved
  locally.
- **Checkout:** the sale, with each line's price, tax and name at the time, is written to `outbox_sales`. The same
  local transaction takes the items off the local stock count. From then on the sale can't be lost. The till then tries
  to upload it straight away, waiting up to 6 seconds, or not at all when the device has no network:
  - **Uploaded:** the receipt shows the server's receipt number.
  - **Not uploaded:** the receipt says *not uploaded yet*. The totals were worked out on the till exactly as the server
    does (`SaleTotals` in `cart.dart`), so the customer's receipt matches what is recorded later.
- **Sync** (`SyncController` in `lib/data/sync.dart`) runs while someone is signed in: at start, when the network comes
  back (`connectivity_plus`), every 2 minutes, and on demand. Each run:
  1. Uploads waiting sales in batches of 20, oldest first. Recorded ones (`created` or `duplicate`) leave the outbox;
     `rejected` ones stay, marked with the reason.
  2. Pulls catalog changes until `has_more` is false. Each page and its cursor are saved in one transaction, so an
     interrupted sync resumes where it stopped.
  3. Refreshes stock counts, less what's still in the outbox.

  Failures retry with exponential backoff: 15 s, 30 s, 1 min, up to the 2-minute interval.
- **Who uploads what:** cashiers upload their own sales. Owners, admins and managers upload everyone's, so a till's
  backlog clears once a manager signs in. Signing out with sales still waiting shows a warning.
- **UI:**
  - The top bar shows *Online*, *Offline · 3 to send* or *2 need attention*.
  - Tapping it opens the details: connection, waiting sales, last sync, refused sales with reasons and *Retry*, and
    *Sync now*.
  - End of day notes sales that haven't uploaded and so aren't in the totals yet.

## Guarantees
- A sale is never lost once checkout completes locally. Refused sales are kept, never deleted.
- Retries never create duplicates, because the server dedupes on `client_sale_id`.
- Prices are fixed at the time of sale (a snapshot on each line).
- A signed-in cashier stays signed in offline: a token refresh that fails on the network keeps the session. Signing in
  for the first time needs the server.

## Limits
- The first sign-in and the first catalog download need the server.
- Stock counts on the till are approximate between syncs. Other tills' sales show up at the next stock refresh.
- End of day comes from the server, so it isn't available offline beyond the note about waiting sales.
