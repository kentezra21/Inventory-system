# Plans, billing and licensing

Each shop runs on a plan the developer sets in the NK Flow Console. The console signs what the shop is entitled to;
the shop's server enforces it, even while offline; the apps grey out what the plan doesn't include.

## Plans

| | Basic | Pro |
|---|---|---|
| POS and Inventory apps | yes | yes |
| Devices that may scan barcodes and enter stock | 1 | 4 |
| Manager dashboard | tables | charts with drill-down |
| Low-stock alerts | on the dashboard | on the dashboard and the manager's phone |
| Sales alerts on the owner's phone (each sale, grouped when busy, with the day's total) | no | yes |
| Staff and customer performance | no | yes |
| Product insights: fast and slow movers, time to sell out | no | yes |
| Expiry tracking | no | yes |
| Receipt archive for auditing | today and yesterday | every receipt, with a copy log |

The Pro features are described in [pro-features.md](pro-features.md).

Every feature is a switch the developer can flip per shop (**Plan & billing** on the shop's page in the console), and
the scanning-device limit can be raised or lowered per shop. Switches marked "Custom for this shop" differ from the
plan's default; changing the plan resets them.

In the apps, a feature the plan doesn't include shows greyed out with **Pay more to unlock**. Tapping it opens
**Contact support to upgrade** with the support contact set on the control plane (`CONTROL_SUPPORT_CONTACT`).

## Billing

The developer sets a **paid-until date** and a **grace period** (7 days by default) for each shop.

| When | What the shop sees |
|---|---|
| Up to and including the paid-until day | everything works |
| The grace days after it | everything works, with a banner: "Payment is overdue. The dashboard and till lock in N days" |
| After the grace period | the **POS till** and the **manager dashboard** are locked, with "Contact support" |
| **Suspend now** switched on | locked at once, whatever the dates |
| The shop's server hasn't reached the console for 30 days | locked ("Licence needs renewing") until it's back online |
| Not activated with its sign-up code yet | locked ("Activate NK Flow"), see [signup.md](signup.md) |

**Record payment** in the console extends the paid-until date by 1, 3, 6 or 12 months and lifts a suspension. Paying
after the due date counts the new month from today, so a shop doesn't pay for days it was locked. Payments are kept in
the shop's history. A shop with no paid-until date never locks.

While locked, the shop's server refuses new sales, reports and the live dashboard feed (HTTP 402,
`subscription_locked`). Sales a till made offline before the lock still upload, so no sale is lost. Products, stock
and sign-in keep working.

## Scanning devices

Only registered devices may use the barcode scanner (camera or USB scanner) and enter stock; the server refuses stock
entries from others (403, `not_capture_device`). Other devices can still type barcodes and search by name. A manager
registers the device they're holding from **Scanning devices** (Inventory app account menu, or the lock icon in a scan
field) and can remove one to free a slot. Each app install has a stable id, sent as `X-Device-Id`.

Managers can also allow **people** to scan, wherever they sign in: **Staff**, then the **Scan** switch beside a
person (`PATCH /staff/{id}` with `can_scan`). Devices and scanning people share the plan's slots (Basic 1, Pro 4); an
extra one is refused with 409 `device_limit`. Allowed people can scan on any device, so an employee doesn't need a
manager to set up their tablet. Entering stock also needs Inventory access and stock capture to be on.

## Reporting an issue

**Report an issue** in the Inventory and POS account menus sends what the person typed (up to 440 characters, with
their name and role) as a `user_report` event. It travels with the error reports to the console's **Errors** page
(filter **Reports**), and is kept and retried if the device is offline. **About and license** states that NK Flow
belongs to NTECK Solutions, the license terms and the support numbers.

## How enforcement works

1. The control plane holds an Ed25519 key pair (created on first start, kept in its database). A shop receives the
   public key when it activates with its sign-up code; release builds have it built in.
2. Every heartbeat reply carries the shop's **entitlement**: plan, features, device limit, paid-until date, grace,
   suspension, support contact, signed with the private key.
3. The shop's API verifies it with that key and stores it (`license` table, migration 000005). An
   entitlement that doesn't verify is ignored; an edited stored copy makes the shop fall back to Basic, never to more.
4. The shop works out billing from the dates on its own clock, in `SHOP_TIMEZONE`, so locks happen on time even
   without internet. It remembers the latest time it has seen, so setting the clock back doesn't undo a lock.
5. A shop not connected to a control plane (no `CONTROL_URL`) runs **unmanaged**: everything on, nothing locks. That
   is for development and self-run installs.

Limits to be aware of: whoever controls a shop's server machine can change its configuration, for example removing
`CONTROL_URL` to run unmanaged. The strongest setup is to host each shop's server yourself (a small VPS per shop, or
one per region), so clients only run the apps. Obfuscating the release builds of the apps (planned) makes tampering
with the apps harder but doesn't change this.

## Settings

| Where | Variable | Purpose |
|---|---|---|
| Control plane | `CONTROL_SUPPORT_CONTACT` | shown under "Contact support to upgrade" and on lock screens |
| Control plane | `CONTROL_TIMEZONE` | time zone billing days are counted in (default `Africa/Nairobi`) |
| Shop API | `CONTROL_PUBLIC_KEY` | verifies entitlements; required with `CONTROL_URL` |
| Shop API | `SHOP_TIMEZONE` | the shop's time zone (default `Africa/Nairobi`) |

## API

| Endpoint | Who | Purpose |
|---|---|---|
| `GET /control/v1/plans` | developer | feature catalog, plan defaults, public key, support contact |
| `PUT /control/v1/installations/{id}/subscription` | developer | plan, feature overrides, device limit, paid-until, grace, suspend |
| `POST /control/v1/installations/{id}/payments` | developer | extend the paid period by `months` |
| `GET /api/v1/license` | any signed-in user | the shop's plan and billing, and whether this device may scan |
| `GET/POST /api/v1/devices`, `DELETE /api/v1/devices/{id}` | owner, admin, manager | scanning devices |

## Trying it without a server

```
flutter run -d chrome --dart-define=DEMO=true --dart-define=DEMO_PLAN=basic
flutter run -d chrome --dart-define=DEMO=true --dart-define=DEMO_PLAN=pro --dart-define=DEMO_BILLING=grace
flutter run -d chrome --dart-define=DEMO=true --dart-define=DEMO_PLAN=pro --dart-define=DEMO_BILLING=locked
```
