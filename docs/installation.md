# Installing NK Flow at a shop

A shop runs NK Flow on one Windows computer: the till PC or the office PC. The installer puts the shop's server and
its database on it, without Docker, so it runs on the minimum PC in [requirements.md](requirements.md). Phones and
tablets on the shop's Wi-Fi use the same server.

```
 Shop's Windows PC                                      Phones and tablets (shop Wi-Fi)
 ┌──────────────────────────────────────────────┐       ┌───────────────────────────────┐
 │ "NK Flow POS" / "NK Flow Inventory"        │       │ Browser: http://<pc>:8080/pos/ │
 │   (app windows, http://localhost:8080)       │◄──────│ or the NK Flow Android apps   │
 │ NK Flow service (server) ── NKFlowDB      │       └───────────────────────────────┘
 │   port 8080                   PostgreSQL 5433│
 └───────────────────┬──────────────────────────┘
                     │ heartbeat, sign-up code
                     ▼
              Your NK Flow Console
```

## For you: building the installer

Once per machine: `winget install JRSoftware.InnoSetup`. Then, from the project folder:

```
.\installer\build-installer.ps1 -Version 1.2.0 -ControlUrl https://console.example.com -ControlPublicKey <key>
```

The key is under **Plans** in the console (`GET /control/v1/plans`). With the URL and key, they're built into the
server: it can't run without a sign-up code or talk to another console (see [signup.md](signup.md)). Without
`-ControlPublicKey` you get a test build.

It produces `installer\out\NKFlowSetup-1.2.0.exe` (about 35 MB): the server, the POS and Inventory apps,
PostgreSQL 17 (server files only; downloaded once into `installer\.cache`), and the setup scripts.

For phones:

```
.\installer\build-android.ps1 -NewKey                          # once: creates your signing key
.\installer\build-android.ps1 -Version 1.2.0 -BuildNumber 12   # NKFlow-POS-1.2.0.apk, NKFlow-Inventory-1.2.0.apk
```

The Android apps are obfuscated, which makes them much harder to take apart. The signing key lives in
`%USERPROFILE%\.nkflow`; **back it up**, because Android only installs updates signed with the same key.
The key was replaced on 1 November 2026 (version 1.2.2), after the earlier one was lost: phones with 1.2.1 or older
must uninstall the old app, once its sales are uploaded, before installing 1.2.2 (see [links.md](links.md)). Keep
`installer\out\symbols\…` with each release: crash reports from obfuscated apps can only be read with them.

## At the shop

1. In the console, **Add shop**, and send the owner the sign-up code.
2. On the shop's PC, run `NKFlowSetup-1.2.0.exe` and accept the Windows prompt.
3. Enter the owner's name, email and a password (8 characters or more).
4. Setup takes about a minute. It:
   - creates the shop's database: PostgreSQL on port 5433, reachable only from this PC, as the service **NKFlowDB**;
   - writes the server's settings to `C:\ProgramData\NKFlow\nkflow.env`, with a random database password and
     sign-in secret, readable only by administrators;
   - installs the server as the service **NKFlow** on port 8080, or the next free port. It starts with Windows,
     waits for the database, and is restarted if it stops;
   - lets phones on the shop's **private** network reach port 8080 (Windows Firewall);
   - backs the database up every night at 23:30 to `C:\ProgramData\NKFlow\backups`, keeping 14 days;
   - adds **NK Flow POS** and **NK Flow Inventory** to the desktop and Start menu. They open in their own window,
     in Microsoft Edge's app mode.
5. Open **NK Flow Inventory**, sign in as the owner, and enter the sign-up code. The shop shows as up in your
   console within a minute.

### Phones and tablets

In NK Flow Inventory: **settings → Connect a phone** shows QR codes for the till and for Inventory.

- **Browser.** Scan with the phone's camera and the app opens in the browser; add it to the home screen.
- **Android app.** On the sign-in screen, tap **Change** next to *Shop server* and scan either code, or type the
  address shown.

Make sure the PC's network is set to **Private** in Windows (Settings → Network → Wi-Fi or Ethernet → Network
profile). On a Public network Windows blocks the phones.

### Silent install

For a technician setting up several shops:

```
NKFlowSetup-1.2.0.exe /VERYSILENT /OWNERNAME="Jane Wanjiku" /OWNEREMAIL=jane@shop.co.ke /OWNERPASSWORD=...
```

## Updating

Run the newer `NKFlowSetup-x.y.z.exe` on the shop's PC. It stops the server, replaces the program files, keeps
the database and settings, and starts it again. The server updates the database itself on start-up.

## Backups and moving to a new PC

Nightly backups are in `C:\ProgramData\NKFlow\backups`. Copy them off the PC now and then: a USB stick, or a cloud
folder. To back up now:

```
powershell -ExecutionPolicy Bypass -File "C:\Program Files\NK Flow\scripts\backup-shop.ps1"
```

To move the shop:

1. Back up on the old PC.
2. Install NK Flow on the new PC.
3. Restore the backup there:

   ```
   "C:\Program Files\NK Flow\pgsql\bin\pg_restore.exe" -h localhost -p 5433 -U nkflow -d nkflow --clean --if-exists <file>
   ```

   The database password is in `nkflow.env`, in `DATABASE_URL`.
4. Give the shop a **new sign-up code** in the console, and activate on the new PC. The old PC disconnects.

## Uninstalling

Use **Settings → Apps → NK Flow → Uninstall**. It removes the services, the firewall rule, the backup task and the
shortcuts, then asks whether to delete the shop's data too. The answer is No by default, which keeps
`C:\ProgramData\NKFlow`.

## Where things are

| What | Where |
|---|---|
| Program | `C:\Program Files\NK Flow` (`server`, `web`, `pgsql`, `scripts`) |
| Settings | `C:\ProgramData\NKFlow\nkflow.env`; restart the NKFlow service after changing it |
| Database | `C:\ProgramData\NKFlow\pgdata` |
| Logs | `C:\ProgramData\NKFlow\logs` (`server.log`, `setup.log`) |
| Backups | `C:\ProgramData\NKFlow\backups` |
| Services | **NKFlow** (server) and **NKFlowDB** (database), in `services.msc` |

## Not yet

- **Receipt printing from the browser apps.** The Edge app windows and phone browsers print through the print
  dialog. Printing straight to a USB or network receipt printer needs the Windows POS app, which needs Visual Studio
  on the build machine. Another option is to have the shop server print for them.
- **HTTPS on the shop network.** Traffic between phones and the shop PC is plain HTTP, which is common on a private
  shop network. Use it only on the shop's own Wi-Fi, never a public one.
