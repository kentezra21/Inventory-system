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

## Quick start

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
[docs/receipt-printing.md](docs/receipt-printing.md) and
[docs/requirements.md](docs/requirements.md) for details.
