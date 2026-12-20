# Low-stock push alerts

Owners and managers on **Pro** ("Low-stock phone alerts") get a notification on their phone when a product runs low or out. It arrives **anywhere, even with the app closed**.

## Sales alerts

Owners can also get a notification for sales (Pro: "Sales phone alerts", switchable per shop in the console):

- The first sale after a quiet spell arrives at once: **Sale 450.00 · Grace**. Sales in the next 3 minutes come
  together in one alert: **4 sales · 1,250.00**. A busy shop doesn't buzz the phone every minute.
- Every sales alert shows the day's total: *Duka Bora · Today: 23 sales, 12,400.00*. There's one sales notification
  a day on the phone, updated in place, rather than a pile of them.
- Sales made offline say so when they upload: **Sale 450.00 (made offline)**.
- They're on for the owner's phone and off for managers' phones. In Inventory, the settings menu has **Sales alerts
  on this phone: on/off**. On Android they have their own channel, *Sales alerts*, so the phone can mute sales and
  keep stock alerts.
- Tapping one opens the dashboard.

They travel the same way as low-stock alerts, below, and arrive anywhere, even with the app closed.

## How it works

```
shop PC (NK Flow server) ──► NK Flow Console (your server) ──► Firebase ──► owner's phone
   notices stock is low          checks the shop's plan,           Google's push
   (a sale, a count…)            sends with your Firebase key      service
```

1. On an owner's or manager's phone, the Inventory app registers with the shop's server (`POST /api/v1/push/devices`). It does this once, while connected to the shop. Signing out unregisters it.
2. When stock drops to the reorder level or runs out, the shop's server sends the alert to your console (`POST /control/v1/ingest/push`, authenticated with the shop's token). One product alerts at most once every 30 minutes for each status.
3. The console checks that the shop is on a plan with phone alerts and isn't locked. It then sends the alert through Firebase Cloud Messaging and tells the shop which phones are gone (app removed), so the shop forgets them.

Shops never hold Firebase secrets: only your console has the key. Each shop can send at most 120 alerts an hour.

**Firebase only delivers while the console is on the internet.** That means once it runs on your hosted server. Until then it works on your PC when the shop PC can reach it, as it does now over the hotspot.

## Setting up Firebase (once, about 10 minutes)

1. Go to <https://console.firebase.google.com>, sign in with your Google account, and click **Create a project**. Call it something like "NK Flow". Google Analytics isn't needed.
2. **Add the Android app.** Project overview → **Add app** → Android. Package name: `com.nkflow.inventory`, nickname "NK Flow Inventory". Click **Register app**, then **Download google-services.json**. Skip the remaining steps (the SDK and Gradle changes): the build script does that part.
3. **Get the console's key.** ⚙ Project settings → **Service accounts** → **Generate new private key**. A `.json` file downloads. **Keep it secret**: anyone with it can send notifications to your users.
4. **Give the key to the console.** Copy it to `secrets\firebase-key.json` in the project folder (that folder is never committed). Add this line to `.env`:
   ```
   CONTROL_FIREBASE_KEY=/secrets/firebase-key.json
   ```
   Restart the console: `docker compose up -d control`. Its log shows `phone alerts on firebase_project=…`.
5. **Build the phone app with Firebase.** Put `google-services.json` in `%USERPROFILE%\.nkflow\`, next to the signing key, or pass it directly:
   ```
   .\installer\build-android.ps1 -Version 1.2.0 -BuildNumber 12 -FirebaseConfig $HOME\Downloads\google-services.json
   ```
   It prints `Push alerts: on (Firebase project …)`. Install the new Inventory APK on the owner's and managers' phones.
6. **Test it.** Sign in on the phone as the owner of a Pro shop and allow notifications. Set a product's reorder level just below its stock, then sell one at the till. The alert arrives within seconds, including with the app closed.

Nothing else changes: shops don't need reinstalling, since the shop server already sends alerts once it runs version 1.1.3 or later.

## When it doesn't arrive

| Check | Where |
|---|---|
| The console has the key | Console log: `phone alerts on`, not `CONTROL_FIREBASE_KEY is not set` |
| The shop is on Pro and not locked | Console → the shop → Plan |
| The phone registered | It must be signed in as owner, admin or manager, with notifications allowed |
| The shop reached the console | Shop's `server.log`: `push alerts aren't set up on the control plane yet` means the console has no key |
| The app was built with Firebase | The build printed `Push alerts: on` |

Only the Android app is set up. iOS needs an Apple developer account and an APNs key added to the Firebase project.
