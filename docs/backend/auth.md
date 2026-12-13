# Authentication & roles

## Tokens
- **Access token:** a JWT (HS256, signed with `JWT_SECRET`) with claims `sub` (user id), `role`, `exp`. It lives 15 minutes by default. Send it as `Authorization: Bearer …`.
- **Refresh token:** 32 random bytes, base64url. Only its SHA-256 hash is stored. It lives 30 days by default and is **single-use**: `/auth/refresh` revokes it and issues a new pair.
- The Flutter `ApiClient` refreshes automatically on a 401 and retries the request once. If the refresh fails, the session is cleared and the app returns to the login screen.

## Wrong passwords
`/auth/login` refuses with 429 `rate_limited` ("Too many failed sign-ins") after, within 15 minutes:

| Failures | Counted for | Stops |
|---|---|---|
| 8 | one account from one address | one person guessing; a cashier who mistypes locks only themself |
| 30 | one account from anywhere | guessing one account from many addresses |
| 60 | one address, any account | trying many accounts |

Signing in clears the first count only. The address is the connection's, or the header named in `TRUSTED_IP_HEADER`
behind a proxy ([../hosting.md](../hosting.md)). Join codes (`/auth/join`) allow 8 wrong codes per address.

## Changing and resetting passwords
- `POST /auth/password` `{"current_password", "new_password"}`: anyone signed in. The new password is 8 to 72
  characters (bcrypt keeps 72 bytes). It revokes all the person's refresh tokens and returns a new pair for this
  device. A wrong current password answers 400 `wrong_password`, not 401, so the apps don't take it for an expired
  session; 8 per account in 15 minutes answer 429.
- `POST /staff/{id}/password` `{"new_password"}`: managers for employees and stock clerks, the owner and admins also
  for managers (`auth.CanManage`). It revokes the person's refresh tokens and doesn't enable a disabled account.
- `POST /auth/owner-reset` `{"email", "code", "new_password"}`: not signed in, for an owner (or admin) who forgot their
  password. The code comes from the developer's console (`POST /control/v1/installations/{id}/owner-reset`). The email
  is checked first (400 `not_owner` otherwise, so a wrong email doesn't use up the code); then the shop's server has
  the console check and use up the code (`POST /control/v1/ingest/owner-reset`, with the shop's token), sets the
  password, revokes the owner's refresh tokens and signs them in. Other errors: `invalid_code`, `code_expired`,
  `not_connected` (409), `control_unreachable` (503); 8 failures per address in 15 minutes answer 429.

Access tokens already issued keep working until they expire (`ACCESS_TOKEN_TTL`, 15 minutes).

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
