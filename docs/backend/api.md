# API

The full contract is [`backend/api/openapi.yaml`](../../backend/api/openapi.yaml). It is served with Redoc at
`http://localhost:8080/docs` in development.

## Conventions
- Base path: `/api/v1`. JSON in and out, snake_case fields.
- Auth: `Authorization: Bearer <access_token>` on everything except `/auth/login` and `/auth/refresh`.
- Money: integer minor units (`price_cents`). Tax: basis points (`tax_rate_bp`, `1600` = 16%).
- Errors: `{"error": {"code": "<code>", "message": "<human text>"}}`. Codes: `bad_request` 400, `unauthorized` 401, `forbidden` 403, `not_found` 404, `conflict` 409, `internal` 500.
- Unknown JSON fields are rejected (400). This catches typos early.

## Endpoints (implemented)

| Method & path | Roles | Purpose |
|---|---|---|
| `GET /healthz` | public | Liveness + DB ping |
| `POST /api/v1/auth/login` | public | Email + password → tokens |
| `POST /api/v1/auth/refresh` | public | Rotate refresh token → new tokens |
| `GET /api/v1/me` | any | Current user |
| `GET /api/v1/products?q=&limit=&offset=` | any | List/search (name contains, exact SKU, exact barcode) |
| `GET /api/v1/products/by-barcode/{code}` | any | **Resolve a scan** (404 if unknown) |
| `GET /api/v1/products/{id}` | any | Get one |
| `POST /api/v1/products` | owner, admin, manager, stock_clerk | Create, with optional `barcodes` |
| `PATCH /api/v1/products/{id}` | owner, admin, manager, stock_clerk | Partial update |
| `POST /api/v1/products/{id}/barcodes` | owner, admin, manager, stock_clerk | Assign a barcode (409 if it belongs to another product) |
| `DELETE /api/v1/products/{id}/barcodes/{code}` | owner, admin, manager, stock_clerk | Remove a barcode |

## Planned
- Inventory: `POST /inventory/movements`, `GET /inventory/levels`
- Sales: `POST /sales`, `GET /sales`
- Sync: `GET /sync/catalog?since=`, `POST /sync/sales` ([sync.md](sync.md))
- Reports & live events: `/reports/*`, `GET /events/stream` ([reports-and-events.md](reports-and-events.md))

## Try it

```bash
TOKEN=$(curl -s localhost:8080/api/v1/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"email":"owner@example.com","password":"change-me-owner-password"}' | jq -r .access_token)

curl -s localhost:8080/api/v1/products -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"sku":"MILK-500","name":"Milk 500ml","price_cents":6500,"tax_rate_bp":1600,"barcodes":["5901234123457"]}'

curl -s localhost:8080/api/v1/products/by-barcode/5901234123457 -H "Authorization: Bearer $TOKEN"
```
