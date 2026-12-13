# NK Flow Console (developer control plane)

The console is the developer's view of every shop running NK Flow: which shops are up, how many people use the POS
and Inventory apps, how often, which errors the apps hit, and each shop's uptime and outages. It sends a phone alert
when a shop goes down and when it comes back.

```
 Shop A                       Shop B                         Developer
 ┌──────────────────────┐     ┌──────────────────────┐       ┌───────────────────────────┐
 │ POS / Inventory apps │     │ POS / Inventory apps │       │ NK Flow Console app      │
 │   │ POST /telemetry  │     │        …             │       │ (PC, web, phone)          │
 │   ▼                  │     │                      │       └────────────┬──────────────┘
 │ Shop API + Postgres  │     │ Shop API + Postgres  │                    │ /control/v1/*
 │   │ heartbeat / 60 s │     │   │                  │       ┌────────────▼──────────────┐
 └───┼──────────────────┘     └───┼──────────────────┘       │ Control plane (cmd/control)│
     └────────────────────────────┴──────────────────────────► own Postgres database     │
                         POST /control/v1/ingest/heartbeat   │ monitor → ntfy → phone     │
                                                             └───────────────────────────┘
```

## What each part does

- **Apps** (`packages/core/lib/src/telemetry/`). Both apps record failed requests (timeouts, no connection, server
  errors 5xx) and crashes, count repeats instead of storing them twice, and post them to their shop's API once a
  minute along with a "still open" ping every 5 minutes. While offline or signed out they keep up to 100 reports and
  send them later. Client errors (4xx) are normal app flow and are not reported.
- **Shop API** (`backend/internal/telemetry/`). `POST /api/v1/telemetry` stores the reports and who was active
  (`app_activity`, `telemetry_events`, migration 000004). Once the shop is activated (see [signup.md](signup.md)), it sends a
  heartbeat every minute: version, database health and latency, people using each app now and today, sales today,
  and any reports not yet shipped. Reports are marked shipped only once the control plane accepts them, so nothing is
  lost while either side is offline.
- **Control plane** (`backend/cmd/control`, `backend/internal/control/`, migrations in `backend/controlmigrations/`).
  Its own binary and its own database. A heartbeat marks the shop up; one that says the database is unreachable marks
  it down. The monitor checks every 20 seconds and marks a shop down after `CONTROL_DOWN_AFTER` (default 3 minutes)
  without a heartbeat. Every down/up change opens or closes an **incident**; uptime is computed from incidents, from
  the shop's first heartbeat onwards. Usage is kept per hour (peaks and daily counts), errors per message.
- **Console app** (`apps/console_app/`). Overview, shops, shop detail, errors, alerts. Refreshes every 30 seconds.

## Running it locally

`docker compose up --build -d` starts the control plane on port 8090 next to the shop API. On first start it creates
the database `dukaflow_control` and the developer account from `CONTROL_DEV_EMAIL` / `CONTROL_DEV_PASSWORD`.

```
cd apps/console_app
flutter run -d windows                                    # or chrome, or a phone
flutter run -d chrome --dart-define=DEMO=true             # sample shops, no server needed
flutter run --dart-define=CONTROL_URL=http://192.168.1.10:8090   # a phone on the LAN
```

To add a shop: **Shops → Add shop** gives a one-time **sign-up code**. The shop's owner enters it in the Inventory
app; the shop's server connects itself and shows as up within a minute. See [signup.md](signup.md) for the whole
flow, moving a shop to a new computer, and what stops a copy being shared.

## Phone alerts

Alerts go through [ntfy](https://ntfy.sh): install the ntfy app, subscribe to a long, random topic name, and set
`CONTROL_NTFY_URL=https://ntfy.sh/<topic>` on the control plane. The topic name is the secret: anyone who knows it can
read the alerts. For a private setup, self-host ntfy or use a protected topic with `CONTROL_NTFY_TOKEN`. Without a URL,
alerts are only logged. **Alerts → Send a test alert** checks the setup.

| Alert | When |
|---|---|
| *Shop* is down | no heartbeat for 3 minutes, or its database is unreachable |
| *Shop* is back up | the next healthy heartbeat, with how long it was down |
| *Shop* connected | the first heartbeat of a new shop |

A shop that is "down" may be off, asleep, without internet, or its server may have stopped. The tills keep selling
offline either way and sync later.

## Deploying the control plane

It runs on the developer's own server, not a shop's: a small VPS is plenty (1 vCPU, 1 GB RAM). Run the same image with
the entrypoint `/control`, put it behind HTTPS (Caddy or similar), and set:

| Variable | Purpose |
|---|---|
| `CONTROL_DATABASE_URL` | its Postgres database (created if missing) |
| `CONTROL_JWT_SECRET` | 32+ characters; signs developer sessions (12 hours) |
| `CONTROL_DEV_EMAIL`, `CONTROL_DEV_PASSWORD` | first developer account (password 12+ characters) |
| `CONTROL_NTFY_URL`, `CONTROL_NTFY_TOKEN` | phone alerts |
| `CONTROL_DOWN_AFTER` | silence before a shop counts as down (default `3m`, minimum `1m`) |
| `CORS_ORIGINS` | allowed origins for the web console |
| `TRUSTED_IP_HEADER` | behind Cloudflare Tunnel: `CF-Connecting-IP`, so sign-in and sign-up code limits see the real address ([hosting.md](hosting.md)) |

## Security

- Shop servers authenticate with a per-shop token (`dkf_…`, 256 bits), received when the shop activates with its
  sign-up code. Only hashes of tokens and codes are stored.
- Wrong sign-up codes are limited to 8 per address per 15 minutes.
- Developer sessions use a separate secret, issuer and audience, so shop tokens and shop logins can't open the console.
- Sign-in is limited to 8 failures per address per 15 minutes.
- No customer data leaves a shop: heartbeats carry counts, versions and error messages only.

## API

| Endpoint | Who | Purpose |
|---|---|---|
| `POST /control/v1/auth/login` | developer | session token |
| `POST /control/v1/ingest/heartbeat` | shop token | heartbeat with usage and reports |
| `GET /control/v1/overview?utc_offset=` | developer | totals, 14-day usage, outages, top errors |
| `POST /control/v1/activate` | shop server, with a sign-up code | the shop's token, signing key and first licence |
| `GET/POST /control/v1/installations` | developer | list shops / add one (returns its sign-up code once) |
| `GET/PATCH/DELETE /control/v1/installations/{id}` | developer | detail with uptime, 30 days, incidents, errors |
| `POST /control/v1/installations/{id}/signup-code` | developer | new sign-up code (earlier unused ones stop working) |
| `POST /control/v1/installations/{id}/owner-reset` | developer | one-time code for an owner who forgot their password (24 hours) |
| `POST /control/v1/ingest/owner-reset` | shop token | the shop checks and uses up an owner's reset code; alerts the developer |
| `POST /control/v1/installations/{id}/dismiss-copy-warning` | developer | clear a "two servers" warning |
| `POST /control/v1/installations/{id}/token` | developer | new token, for connecting a server by hand |
| `GET /control/v1/incidents`, `GET /control/v1/errors` | developer | outage and error lists with filters |
| `GET /control/v1/alerts`, `POST /control/v1/alerts/test` | developer | alert channel and test |

## Plans and billing

Each shop's page has a **Plan & billing** card: Basic or Pro, per-shop feature switches, the scanning-device limit, the
paid-until date and grace period, **Suspend now**, and **Record payment**. The heartbeat reply carries the shop's
signed entitlement, so changes reach the shop within a minute. See [plans.md](plans.md).

Connecting a server by hand (**More → Connect by hand (token)**) still works: its server then needs
`CONTROL_URL`, `CONTROL_TOKEN` and `CONTROL_PUBLIC_KEY`, and the console shows all three lines.
