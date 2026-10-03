# Inventory System

Inventory management + point of sale, with a live sales dashboard for owners and managers.

| Part | Tech | Path |
|---|---|---|
| API | Go, PostgreSQL, Docker | [`backend/`](backend/) |
| Inventory app (+ dashboard) | Flutter — Android, iOS, Windows, Web | [`apps/inventory_app/`](apps/inventory_app/) |
| POS app | Flutter — Android, iOS, Windows, Web | [`apps/pos_app/`](apps/pos_app/) |
| Shared Dart code | models, API client, auth, barcode scanning | [`packages/core/`](packages/core/) |
| Documentation | | [`docs/`](docs/README.md) |

Both apps scan barcodes (camera, USB/Bluetooth scanner, or typing) and resolve them through the same
`GET /api/v1/products/by-barcode/{code}` endpoint, so a barcode registered in the Inventory app is
immediately sellable in the POS.

## Quick start

```bash
cp .env.example .env            # edit the secrets
docker compose up --build       # Postgres + API on http://localhost:8080
curl http://localhost:8080/healthz

flutter pub get                 # once, from the repo root (pub workspace)
cd apps/inventory_app && flutter run -d windows
cd apps/pos_app       && flutter run -d chrome
```

Sign in with `SEED_OWNER_EMAIL` / `SEED_OWNER_PASSWORD` from `.env`.
API reference: <http://localhost:8080/docs> (development only).

See [docs/backend/setup.md](docs/backend/setup.md) and [docs/frontend/setup.md](docs/frontend/setup.md) for details.
