# Authentication & roles

## Tokens
- **Access token:** a JWT (HS256, signed with `JWT_SECRET`) with claims `sub` (user id), `role`, `exp`. It lives 15 minutes by default. Send it as `Authorization: Bearer …`.
- **Refresh token:** 32 random bytes, base64url. Only its SHA-256 hash is stored. It lives 30 days by default and is **single-use**: `/auth/refresh` revokes it and issues a new pair.
- The Flutter `ApiClient` refreshes automatically on a 401 and retries the request once. If the refresh fails, the session is cleared and the app returns to the login screen.

## Roles

| Role | Catalog read & scan | Create/edit products & stock | Sell (POS) | Dashboard & reports |
|---|---|---|---|---|
| owner | ✓ | ✓ | ✓ | ✓ |
| admin | ✓ | ✓ | ✓ | ✓ |
| manager | ✓ | ✓ | ✓ | ✓ |
| stock_clerk | ✓ | ✓ | | |
| cashier | ✓ | | ✓ | |

Enforced server-side with `auth.RequireRole(...)` route groups in `internal/server/server.go`. The apps also hide
actions a role can't perform (`Role.canManageCatalog`, `Role.canViewDashboard` in `packages/core`).

## First account
When the `users` table is empty, the API creates an `owner` from `SEED_OWNER_EMAIL` / `SEED_OWNER_PASSWORD`.
Change that password and use real emails before going live. A user-management API is planned.
