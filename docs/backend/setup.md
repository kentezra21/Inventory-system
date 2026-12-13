# Backend setup

## Requirements
- Docker Desktop (runs Postgres and the API)
- Go 1.27+ (only to run the API or tests outside Docker)

## Run with Docker

```bash
cp .env.example .env     # set POSTGRES_PASSWORD, JWT_SECRET, SEED_OWNER_*
docker compose up --build
```

| Service | URL |
|---|---|
| API | http://localhost:8080 |
| API docs (Redoc, dev only) | http://localhost:8080/docs |
| Postgres | localhost:5432 |
| Adminer (DB browser) | http://localhost:8081, after `docker compose --profile tools up` |

On startup the API:
1. applies pending migrations (embedded in the binary from `backend/migrations/`),
2. creates an `owner` account from `SEED_OWNER_EMAIL` / `SEED_OWNER_PASSWORD`, but only if the database has no users yet.

## Run the API locally (Postgres still in Docker)

```bash
docker compose up -d db
cd backend
export DATABASE_URL="postgres://inventory:<password>@localhost:5432/inventory?sslmode=disable"
export JWT_SECRET="<at least 32 chars>"
go run ./cmd/api
```

## Configuration

| Variable | Default | Notes |
|---|---|---|
| `APP_ENV` | `development` | `production` disables `/docs` and `/openapi.yaml` |
| `HTTP_ADDR` | `:8080` | |
| `DATABASE_URL` | required | `postgres://…` |
| `JWT_SECRET` | required | ≥ 32 characters |
| `ACCESS_TOKEN_TTL` | `15m` | Go duration |
| `REFRESH_TOKEN_TTL` | `720h` | 30 days |
| `CORS_ORIGINS` | `*` | Comma-separated. Set real origins in production (needed by Flutter web). |
| `SEED_OWNER_EMAIL` / `SEED_OWNER_PASSWORD` | empty | First owner account |
| `TRUSTED_IP_HEADER` | empty | Behind a proxy that is the only way in: the header it sets to the client's address, e.g. `CF-Connecting-IP` for Cloudflare Tunnel. Empty uses the connection's address. Used by sign-in limits. Also read by the control plane. |
| `PUBLIC_URL` | empty | A hosted shop's address, e.g. `https://duka.example.com`. "Connect a phone" shows it instead of the machine's network addresses. |

## Tests

```bash
cd backend
go test ./...                                    # unit tests
TEST_DATABASE_URL="postgres://…/inventory_test?sslmode=disable" go test ./...   # + DB integration tests
```

Point `TEST_DATABASE_URL` at a disposable database: the tests apply migrations and insert rows.

## Code layout

| Package | Responsibility |
|---|---|
| `cmd/api` | Entrypoint: config, migrate, seed, HTTP server, graceful shutdown |
| `internal/config` | Environment configuration |
| `internal/db` | pgx pool, migrations, Postgres error helpers |
| `internal/httpx` | JSON responses, typed API errors, request decoding |
| `internal/auth` | JWT + refresh tokens, password hashing, auth middleware, login handlers |
| `internal/products` | Product catalog and barcodes |
| `internal/server` | Router and middleware wiring |
| `api` | `openapi.yaml` (embedded) and the Redoc page |
| `migrations` | SQL migrations (golang-migrate format) |

### Adding a migration
Create `NNNNNN_name.up.sql` and `NNNNNN_name.down.sql` in `backend/migrations/` with the next number. They apply on the next API start.

### Adding an endpoint
1. Add the store method (SQL) and handler in the feature package.
2. Register the route in `internal/server/server.go` with the right `auth.RequireRole(...)` group.
3. Document it in `api/openapi.yaml`.
