# NK Flow links and how to use them

Your own reference: every address you, your clients and their staff need, with ready-made messages for WhatsApp or
email. Two setups:

- **Now (MiFi demo):** everything runs on your PC. Your PC's address on the MiFi is **192.168.0.212**; check it each
  time, because "Start NK Flow" prints it and the MiFi can hand out a new one.
- **Later (VPS):** the same links on your domain. Replace `yourdomain` once you've bought it (see
  [hosting.md](hosting.md)).

## 1. Links to give clients

| What | Now (MiFi) | Later (VPS) |
|---|---|---|
| **Get NK Flow page**: downloads and setup steps | `http://192.168.0.212:8091/get` | `https://console.yourdomain/get` |
| The same, with their sign-up code filled in | `http://192.168.0.212:8091/get?code=XXXX-XXXX-XXXX` | `https://console.yourdomain/get?code=XXXX-XXXX-XXXX` |
| Windows installer (the shop's PC) | `http://192.168.0.212:8091/downloads/NKFlowSetup-1.2.2.exe` | `https://console.yourdomain/downloads/NKFlowSetup-<version>.exe` |
| POS app for Android phones | `http://192.168.0.212:8091/downloads/NKFlow-POS-1.2.2.apk` | `https://console.yourdomain/downloads/NKFlow-POS-<version>.apk` |
| Inventory app for Android phones | `http://192.168.0.212:8091/downloads/NKFlow-Inventory-1.2.2.apk` | `https://console.yourdomain/downloads/NKFlow-Inventory-<version>.apk` |

The **Get NK Flow page is the one link to remember**: it always offers the newest installer and apps. If a client's
PC has neither WhatsApp nor email, type it into the browser's address bar, then type the sign-up code on the page.

The console makes the sign-up link for you: **Shops → the shop → New sign-up code → Copy message for WhatsApp** (or
**Copy download link**).

**Phones that have an older NK Flow app (1.2.1 or before):** the apps from 1.2.2 on are signed with a new key, so
Android won't update over the old ones. On each such phone: open the old POS app while connected to the shop and
check the top bar says *Online* with nothing waiting to send (uninstalling deletes sales it hasn't uploaded), then
uninstall the old app and install the new one. Later versions update normally.

## 2. Where each shop opens NK Flow

| Who | Address |
|---|---|
| On the shop's own PC (after installing) | desktop icons **NK Flow POS** and **NK Flow Inventory** (or `http://localhost:8080/pos/` and `/inventory/`) |
| Phones and tablets on the shop's Wi-Fi | `http://<shop PC's address>:8080/pos/` and `/inventory/`; **Inventory → settings → Connect a phone** shows it as a QR code |
| Android apps | on the sign-in screen, **Shop server → Change**, scan that QR code |
| A shop you host on the VPS (no PC) | `https://<shop>.yourdomain/pos/` and `/inventory/` |
| Your demo shop on your PC (phones on the MiFi) | `http://192.168.0.212:8080/pos/` and `/inventory/` |

## 3. Your own links (never send these)

| What | Now | Later |
|---|---|---|
| Your console (web) | `http://localhost:5103` on your PC | `https://nkflow-vps.<your-tailnet>.ts.net` (Tailscale) |
| Console address in the console app | `http://localhost:8090` | the same tailnet address |
| The console's shop-facing side | `http://192.168.0.212:8091` | `https://console.yourdomain` |

The console holds every shop and its billing: show it to nobody. Developer sign-in isn't reachable from the MiFi or
the internet, only from your PC (and later your Tailscale devices).

## 4. Showing a client how to install, from scratch, on the same MiFi

Before: double-click **Start NK Flow.cmd** on your PC, and make sure Windows treats the MiFi as a **Private** network
on your PC (Settings → Network & internet → Wi-Fi → the MiFi → Private).

1. **Your console:** Shops → **Add shop** with the client's shop name. Copy the sign-up code.
2. **Their PC:** connect to your MiFi. In the browser, open `http://192.168.0.212:8091/get` and enter the code (or
   send them the link with the code).
3. Download and run **NKFlowSetup-1.2.2.exe**. Windows may say it protected the PC: **More info → Run anyway** (the
   installer isn't code-signed yet). Accept the admin prompt.
4. Enter the owner's name, email and a password (8 characters or more). Setup takes about a minute and adds **NK Flow
   POS** and **NK Flow Inventory** to the desktop.
5. Open **NK Flow Inventory**, sign in as the owner, and enter the sign-up code under **Activate NK Flow**. Within a
   minute the shop shows as **up** in your console, and you get a "connected" alert.
6. Show the rest: add products, then **settings → Connect a phone** and scan the QR code with a phone on the MiFi to
   open the till; make a sale and watch it on the dashboard.

Good to know:

- This demo installer is a **test build** that reports to your PC at `192.168.0.212:8091`. If your PC's address
  changes, the shop shows as down until you rebuild the installer
  (`.\installer\build-installer.ps1 -Version 1.2.2 -ControlUrl http://<new address>:8091`) or edit `CONTROL_URL` in
  `C:\ProgramData\NKFlow\nkflow.env` on their PC and restart the **NKFlow** service.
- **They didn't buy:** uninstall on their PC (Settings → Apps → NK Flow → Uninstall, answer **Yes** to deleting the
  data) and delete the shop in your console.
- **They bought:** once your VPS is live, on their PC set `CONTROL_URL=https://console.yourdomain` in
  `C:\ProgramData\NKFlow\nkflow.env`, restart the **NKFlow** service, add the shop in the VPS console and activate it
  with that new sign-up code. Give new shops the release installer built for your domain (with
  `-ControlPublicKey`), which can't be pointed elsewhere.

## 5. Forgotten passwords

| Who forgot | What happens |
|---|---|
| An employee or stock clerk | A manager or the owner: **Inventory → Staff → ⋮ → Reset password**, and tell them the new one |
| A manager | The owner: same place |
| **The owner** | **You**: in the console, **Shops → the shop → Owner password reset → Make reset code → Copy message for WhatsApp**. The owner taps **Forgot password?** on the sign-in screen and enters their email, the code and a new password. The code works once, for 24 hours, only for that shop; you get an alert when it's used. The shop's PC must be online so it can check the code with you. |
| Anyone who remembers theirs | **Account menu → Change password** (on a PC, the help button by their name). Their other devices are signed out. |

Send a reset code only to the owner, on a number you know is theirs: whoever has it can take over the account.

## 6. Messages to copy

**Sign-up and download** (the console's **Copy message for WhatsApp** writes this with the real code and link):

> Welcome to NK Flow! Your sign-up code for *Shop name* is XXXX-XXXX-XXXX
> Download NK Flow and follow the steps here: http://192.168.0.212:8091/get?code=XXXX-XXXX-XXXX
> The code works once, until *date*.

**Phone apps only:**

> NK Flow for your phone. Open this link on the phone and tap the app to download it:
> http://192.168.0.212:8091/get
> Then, in the app, tap "Change" next to Shop server and scan the QR code from NK Flow Inventory on the shop's
> computer (settings, Connect a phone).

**Owner password reset** (the console's **Copy message for WhatsApp** writes this):

> NK Flow: your password reset code for *Shop name* is XXXX-XXXX-XXXX
> On the NK Flow sign-in screen, tap "Forgot password?" and enter your email, this code and a new password.
> It works once, until *date*. Don't share it with anyone.

**Staff joining** (from Inventory → Staff → Add employee):

> You've been added to *Shop name* on NK Flow. On the NK Flow sign-in screen, tap "New staff? Join with a code" and
> enter: XXXX-XXXX. It works once, for 7 days.
