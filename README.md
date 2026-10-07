# Dukaflow

Inventory management + point of sale for shops, with a live sales dashboard for owners and managers, and a
developer console that monitors every shop.

| Part | Tech | Path |
|---|---|---|
| API | Go, PostgreSQL, Docker | [`backend/`](backend/) |
| Inventory app (+ dashboard) | Flutter — Android, iOS, Windows, Web | [`apps/inventory_app/`](apps/inventory_app/) |
| POS app | Flutter — Android, iOS, Windows, Web | [`apps/pos_app/`](apps/pos_app/) |
| Dukaflow Console (developer) | Flutter — Android, iOS, Windows, Web; Go control plane | [`apps/console_app/`](apps/console_app/), [`backend/cmd/control/`](backend/cmd/control/) |
| Shared Dart code | models, API client, auth, barcode scanning | [`packages/core/`](packages/core/) |
| Documentation | | [`docs/`](docs/README.md) |

Both apps scan barcodes (camera, USB/Bluetooth scanner, or typing) and resolve them through the same
`GET /api/v1/products/by-barcode/{code}` endpoint, so a barcode registered in the Inventory app is
immediately sellable in the POS.

## Start everything in one click

Double-click **`Start Dukaflow.cmd`** in this folder (or run `scripts/create-shortcuts.ps1` once for desktop
shortcuts). It starts Docker Desktop if needed, builds the three apps for the browser when their code has changed,
starts the database, the shop server, the console server and a small web server, then opens:

| App | Address |
|---|---|
| POS | http://localhost:5101 |
| Inventory | http://localhost:5102 |
| Dukaflow Console | http://localhost:5103 |

**`Stop Dukaflow.cmd`** stops it all; data is kept. `Start Dukaflow.cmd -Rebuild` rebuilds everything. Ready-built apps
use far less memory than running three `flutter run` sessions.

## Quick start (development)

```bash
cp .env.example .env            # edit the secrets
docker compose up --build       # Postgres + API on :8080 + console control plane on :8090
curl http://localhost:8080/healthz

flutter pub get                 # once, from the repo root (pub workspace)
cd apps/inventory_app && flutter run -d windows
cd apps/pos_app       && flutter run -d chrome
cd apps/console_app   && flutter run -d windows   # developer console
```

Sign in with `SEED_OWNER_EMAIL` / `SEED_OWNER_PASSWORD` from `.env` (the console uses `CONTROL_DEV_EMAIL` /
`CONTROL_DEV_PASSWORD`). Add `--dart-define=DEMO=true` to any app to run it on built-in sample data.
API reference: <http://localhost:8080/docs> (development only).

See [docs/backend/setup.md](docs/backend/setup.md), [docs/frontend/setup.md](docs/frontend/setup.md),
[docs/console.md](docs/console.md), [docs/plans.md](docs/plans.md), [docs/pro-features.md](docs/pro-features.md),
[docs/receipt-printing.md](docs/receipt-printing.md), [docs/signup.md](docs/signup.md), [docs/installation.md](docs/installation.md) and
[docs/requirements.md](docs/requirements.md) for details.
