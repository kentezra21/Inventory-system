# Signing up shops, and keeping copies paid for

A new shop is connected to you with a one-time **sign-up code**. Nothing is typed into configuration files. The same
code is what stops the software being shared with a shop that hasn't paid.

## Adding a shop

1. In the Dukaflow Console: **Shops → Add shop**, with the shop's name and a contact.
2. The console shows the sign-up code, for example `K7QM-4XPT-9HDW`. **Copy message for WhatsApp** copies a ready
   message for the owner. The code works **once**, for **7 days**, and is shown only once; you can make a new one any
   time from the shop's page.
3. At the shop, Dukaflow is installed and started. Until it's activated, the till and the manager dashboard show
   **Activate Dukaflow**.
4. The owner (or an admin) signs in to the Inventory app and types the code. Spaces, dashes and lower case don't
   matter.
5. The shop's server trades the code for its own token, the key its licences are checked with, and its first
   licence. It shows as up in the console within a minute, and you get a "set up" alert.

Other staff who open the app before then are told to ask the owner.

The shop's page shows **Sign-up**: waiting (with the last four characters of the code sent and when it expires),
expired, or activated (when, and from which address).

## Moving a shop to a new computer

**New sign-up code** on the shop's page. When the new code is used, the server the shop ran on before is told it is
no longer the shop's on its next heartbeat, and locks with **Activate Dukaflow**. Data on the old computer stays there;
move it with a database backup.

## What keeps copies paid for

| Protection | How |
|---|---|
| One-time codes | A code works once and expires after 7 days. Wrong codes are limited to 8 per address per 15 minutes; a code has about 56 bits, so it can't be guessed. |
| One server per shop | Activating with a new code disconnects the previous server. A copied server whose shop is set up again stops working. |
| Two servers on one licence | If heartbeats keep coming from two server processes with the same token (an older one still running next to a newer one), the console marks the shop **Running on two servers?** and alerts your phone. Give the shop a new code to cut the other off, or pause it under Plan & billing. A single restart doesn't trigger it. |
| Licences need renewing | Every heartbeat renews the shop's licence. A server that hasn't reached you for **30 days** locks ("Licence needs renewing") until it's back online, so blocking your server doesn't dodge a suspension or an unpaid bill. |
| Signed licences | Licences are signed with your key; an edited one is ignored and the shop falls back to Basic. |
| Built-in control plane (release builds) | Build the shop images with your console's address and key built in (below). Then the server can't run unmanaged, can't be pointed at another control plane, and needs a sign-up code to work at all. |

Development builds read `CONTROL_URL` from the environment, and with no `CONTROL_URL` run unmanaged (everything on,
nothing locked). **Only give shops release builds.**

What this doesn't cover: someone with the source code can build their own copy. Keep the repository private, and host
shops' servers yourself where you can (see [plans.md](plans.md)).

## Release builds for shops

```
docker build \
  --build-arg PIN_CONTROL_URL=https://console.example.com \
  --build-arg PIN_CONTROL_PUBLIC_KEY=<the key under Plans in the console> \
  -t dukaflow-api:1.2.0 ./backend
```

or set `PIN_CONTROL_URL` and `PIN_CONTROL_PUBLIC_KEY` in `.env` and run `docker compose build api`. The server logs
`"pinned": true` at start. The key must be the console's: an activation reply signed with any other key is refused.

## Connecting by hand

For servers you manage yourself, **More → Connect by hand (token)** on the shop's page still issues a token for
`CONTROL_TOKEN` and `CONTROL_PUBLIC_KEY`. The local development shop is connected this way.

## API

| Endpoint | Who | Purpose |
|---|---|---|
| `GET /api/v1/activation` | any signed-in user | `unmanaged`, `needs_activation` or `activated`, with the shop name |
| `POST /api/v1/activation` `{"code": "K7QM-4XPT-9HDW"}` | owner, admin | activate (or move) the shop |
| `POST /control/v1/activate` | the shop's server | trade a code for the token, key and first licence |
| `POST /control/v1/installations/{id}/signup-code` | developer | new code |
| `POST /control/v1/installations/{id}/dismiss-copy-warning` | developer | clear the warning |

While a shop isn't activated, new sales and reports answer 402 `not_activated`; after 30 days without reaching the
console, 402 `licence_offline`. Migration 000008 (shop) stores the connection; control migration 000003 adds sign-up
codes and the copy warning.

## Trying it

`DEMO_BILLING=not_activated` shows the activation screen in the apps without a server; any 12-character code
activates (except `AAAA-AAAA-AAAA`, which is refused).

```
flutter run -d chrome --dart-define=DEMO=true --dart-define=DEMO_PLAN=pro --dart-define=DEMO_BILLING=not_activated
```
