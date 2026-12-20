# Hosting on a VPS

One small Linux server (2 vCPU, 2 GB RAM, Ubuntu 24.04) runs the NK Flow Console and the shop servers of shops that
have no PC. It has **no open inbound ports**:

- **Tailscale** is how you reach it: SSH, the console, the database. Only your own devices are on your tailnet.
- **Cloudflare Tunnel** carries everyone else: shops' heartbeats and activation, and hosted shops' tills and phones.
  The VPS dials out to Cloudflare; nothing dials in.

```
 Your laptop and phone ── Tailscale ──┐
                                      ▼
            ┌──────────────────────────────────────────────┐
            │ VPS: all inbound ports closed                │
            │   control :8090      ◄──┐                    │
            │   shop-<name> :8080  ◄──┴── cloudflared ─────┼──► Cloudflare
            │   postgres (localhost only)                  │        ▲
            └──────────────────────────────────────────────┘        │
                       Shop PCs (installer), hosted shops' tills ───┘
```

Everything for it is in [`deploy/`](../deploy): the compose file, `init.sh`, `add-shop.sh`, `backup.sh`, and
`publish.ps1`, which sends it all from your PC.

| Who | Reaches | Through |
|---|---|---|
| Everyone | console: `/healthz`, `/get`, `/downloads/…`, `/control/v1/ingest/…`, `/control/v1/activate`, `/control/v1/signup/lookup` | Cloudflare Tunnel, by path; anything else is 404 |
| Everyone | each hosted shop, all of it, at `<shop>.yourdomain` | Cloudflare Tunnel |
| You only | SSH, the console's developer API and app, Postgres, Adminer | Tailscale |

The tunnel has no fixed IP to block and Cloudflare decrypts the traffic it carries; Tailscale traffic is end-to-end
encrypted and never touches Cloudflare. If you'd rather not use Cloudflare, open only 443 to Caddy and keep the rest
on Tailscale.

## 1. Tailscale (do this first, before closing anything)

1. Make a Tailscale account (the free personal plan is enough) and install Tailscale on your laptop and phone.
2. On the VPS, connected through the provider's SSH or web console:

   ```
   curl -fsSL https://tailscale.com/install.sh | sh
   sudo tailscale up --ssh --hostname nkflow-vps
   ```

   Open the link it prints and sign in. `--ssh` lets Tailscale handle SSH: no keys or passwords to manage.
3. In the Tailscale admin page, **Machines → nkflow-vps → … → Disable key expiry**. A server whose key expires falls
   off your tailnet.
4. Also in the admin page, **DNS**: check **MagicDNS** is on and turn on **HTTPS certificates** (for step 7).
5. From your laptop, **in a new window**:

   ```
   ssh root@nkflow-vps
   ```

   It works over the tailnet. Keep this window open until the end.
6. Close every inbound port, in two places:
   - **The provider's cloud firewall** (DigitalOcean, Vultr and Hetzner have one, free): a firewall with **no inbound
     rules** attached to the VPS. It sits outside the VM, so nothing inside, Docker included, can open a hole in it.
   - **ufw** on the VPS, allowing only the tailnet:

     ```
     sudo ufw default deny incoming
     sudo ufw default allow outgoing
     sudo ufw allow in on tailscale0
     sudo ufw enable
     ```

   Docker-published ports skip ufw, which is why the cloud firewall matters, and why the compose file publishes
   nothing except on `127.0.0.1`.
7. Turn off the normal SSH server; Tailscale SSH doesn't use it:

   ```
   sudo systemctl disable --now ssh.socket ssh.service
   ```

8. Check from your laptop (PowerShell), with the VPS's public IP:

   ```
   Test-NetConnection 203.0.113.10 -Port 22
   ```

   `TcpTestSucceeded : False` is what you want, while `ssh root@nkflow-vps` still works.

If Tailscale ever stops working on the VPS, the provider's web console (in their dashboard) still gets you in. That's
the break-glass door: keep your provider account on two-factor sign-in.

**Optional: tighten who may SSH in.** In **Access controls**, with the VPS started as
`sudo tailscale up --ssh --hostname nkflow-vps --advertise-tags=tag:server`:

```json
{
  "tagOwners": { "tag:server": ["autogroup:admin"] },
  "acls": [{ "action": "accept", "src": ["autogroup:member"], "dst": ["tag:server:*"] }],
  "ssh": [{ "action": "check", "src": ["autogroup:member"], "dst": ["tag:server"], "users": ["root", "autogroup:nonroot"] }]
}
```

`check` asks you to sign in to Tailscale again (every 12 hours) before SSH opens, so a stolen laptop isn't enough.

### The console on your tailnet

The control plane listens on `127.0.0.1:8090` only. Share it with your tailnet over HTTPS:

```
sudo tailscale serve --bg 8090
```

It's then at `https://nkflow-vps.<your-tailnet>.ts.net`, from your devices only. Build the console app for it:

```
flutter build apk --dart-define=CONTROL_URL=https://nkflow-vps.<your-tailnet>.ts.net
```

Add that address to the control plane's `CORS_ORIGINS` if you use the web console.

### The console on your PC's desktop

```
.\scripts\install-console.ps1
```

It builds the console, connected to the VPS, as a program with its own window and a desktop shortcut. It runs at
`http://localhost:5199`, which must be in `CONTROL_CORS_ORIGINS`. Run it again after changing the console app.

### Forgot the console password

`publish.ps1` puts `reset-console-password.sh` on the VPS. From your PC:

```
ssh -t root@nkflow-vps /opt/nkflow/reset-console-password.sh
```

It asks for a new password twice, and ends a 15-minute lockout. Shops, licences and the signing key aren't touched.

## 2. The domain and Cloudflare Tunnel (after buying the domain)

1. Make a Cloudflare account, **Add a site** with your domain, Free plan. Cloudflare shows two nameservers.
2. At Namecheap: **Domain List → Manage → Nameservers → Custom DNS**, enter Cloudflare's two, save. It takes minutes
   to a few hours.
3. In Cloudflare: **Zero Trust → Networks → Tunnels → Create a tunnel → Cloudflared**, name it `nkflow-vps`, and copy
   its token. It runs as the `cloudflared` container, next to the others (`TUNNEL_TOKEN` in `.env`).
4. **Public hostnames** for the tunnel:

   | Hostname | Path | Service |
   |---|---|---|
   | `console.yourdomain` | `^/(healthz\|get\|downloads/.+\|control/v1/(ingest/.+\|activate\|signup/lookup))$` | `http://control:8090` |
   | `<shop>.yourdomain`, one per hosted shop | (empty) | `http://shop-<shop>:8080` |

   Add nothing else for the console: a request matching no rule gets a 404, so the developer API never reaches the
   internet.

## 3. Settings behind the tunnel

The compose file and `add-shop.sh` set these; they're listed so you know what each does.

| Where | Setting | Value |
|---|---|---|
| Control plane and every hosted shop | `TRUSTED_IP_HEADER` | `CF-Connecting-IP`. Cloudflare sets it to the real client address on every request; it's only safe because the tunnel is the only way in. |
| Every hosted shop | `PUBLIC_URL` | `https://<shop>.yourdomain`, shown by **Connect a phone** |
| Every hosted shop | `CONTROL_URL` | `http://control:8090`: shops reach the console inside the VPS, not through Cloudflare |
| Both | `APP_ENV` | `production` (hides `/docs`) |
| Both | `CORS_ORIGINS` | the real addresses, not `*` |
| Shop installer and APKs | `PIN_CONTROL_URL` | `https://console.yourdomain`, built in (see [signup.md](signup.md)). Pick the domain once: changing it means reinstalling every shop. |

A request without `CF-Connecting-IP` (a hosted shop calling the console inside the VPS, or you over Tailscale) is
counted by the address it came from, so each shop has its own sign-up code limit.

## 4. First deployment

1. On the VPS (over Tailscale SSH), install Docker:

   ```
   curl -fsSL https://get.docker.com | sh
   ```

2. On your PC, from the project folder, send the files, the server image and the web apps:

   ```
   .\deploy\publish.ps1 -Server nkflow-vps -Version 1.2.0
   ```

   It builds the server image with Docker Desktop and the two web apps with Flutter, and copies them over
   `ssh`/`scp`. Nothing is built on the VPS, and the source code never goes there.
3. On the VPS:

   ```
   cd /opt/nkflow
   ./init.sh          # .env with new secrets, and the folders
   nano .env          # DOMAIN, CONTROL_DEV_EMAIL/PASSWORD, CONTROL_CORS_ORIGINS, TUNNEL_TOKEN
   docker compose up -d
   sudo tailscale serve --bg 8090
   ```

4. Add the console's public hostname to the tunnel (section 2), then check `https://console.yourdomain/healthz`
   answers `{"status":"ok"}` from your phone on mobile data.
5. Sign in to the console app, then remove `CONTROL_DEV_PASSWORD` from `.env`: it's only used the first time.
6. For phone alerts, copy the Firebase key into `/opt/nkflow/secrets/`, then
   `chown 65532:65532 secrets/firebase-key.json && chmod 600 secrets/firebase-key.json`, set
   `CONTROL_FIREBASE_KEY=/secrets/firebase-key.json` and run `docker compose up -d`.

## 5. Adding a hosted shop

```
cd /opt/nkflow
./add-shop.sh mama-duka jane@example.com "Jane Wanjiku" Africa/Lusaka
```

It asks for the owner's password, then:

- creates the database `shop_mama_duka`, with its own database user that can't open other shops' or the console's
  databases;
- writes `shops/mama-duka.env` (its secrets, readable only by root) and `shops/mama-duka.yml`, and adds the file to
  `COMPOSE_FILE` in `.env`;
- starts `shop-mama-duka`, which creates the owner's account, then deletes the password from the file.

It ends with the three steps left to you: the tunnel hostname, **Add shop** in the console, and the sign-up code for
the owner, who opens `https://mama-duka.yourdomain/inventory/`. Owners can't change their password in the apps yet,
so let them choose it.

## 6. Updating

```
.\deploy\publish.ps1 -Server nkflow-vps -Version 1.2.1
```

It sends the new image and web apps and runs `docker compose up -d`, which restarts what changed. Shops update their
databases on start. `-SkipWeb` sends only the server; `-SkipImage -SkipWeb` only the scripts.

## 7. Backups

`backup.sh` dumps the console's database and every shop's to `backups/<date>/<database>.dump`, and keeps 14 days.
Run it every night with cron (`crontab -e`):

```
0 21 * * * /opt/nkflow/backup.sh >> /var/log/nkflow-backup.log 2>&1
```

21:00 UTC is midnight in Nairobi, 23:00 in Lusaka. Backups on the VPS don't survive losing the VPS, so also keep
copies elsewhere:

- **Off the VPS automatically:** `apt install rclone`, `rclone config` a remote (Cloudflare R2 or Backblaze B2 both
  have a free tier), and set `BACKUP_RCLONE_REMOTE=<remote>:<bucket>` in `.env`. The backups hold customers' names and
  sales: use a private bucket.
- **To your PC:** `scp -r root@nkflow-vps:/opt/nkflow/backups D:\NKFlow-backups` over Tailscale.
- **The whole VPS:** turn on the provider's backups.

To restore one shop:

```
docker compose stop shop-mama-duka
docker compose exec -T postgres pg_restore -U nkflow --clean --if-exists -d shop_mama_duka < backups/<date>/shop_mama_duka.dump
docker compose start shop-mama-duka
```

Try it once before you need it.

## 8. Remote addresses for shops on their own PC

A shop installed on its own PC works on its Wi-Fi. With remote addresses on, it also gets
`https://<shop>.nkflow.tech`, so the owner and managers open Inventory (and the till) on any Wi-Fi or mobile data.
The shop's PC connects out to Cloudflare with `cloudflared`, which the installer includes (signed by Cloudflare):
no port is opened on the shop's router. Tills on the shop's Wi-Fi keep using the PC's local address, so they still
sell when the internet is down.

It's automatic: the console makes the address the first time the shop's server reports in after activation, and
sends it the tunnel's token. The address follows the shop's name (`Mama's Duka` → `mamas-duka`), and stays the same
when the shop moves to a new PC. It shows on the shop's page in the console and under **Connect a phone** in
Inventory (**From anywhere**). Deleting the shop removes it.

To switch it on, once:

1. **The API token.** Cloudflare → **My Profile → API Tokens → Create Token → Custom token**:
   - Permissions: **Account / Cloudflare Tunnel / Edit** and **Zone / DNS / Edit**.
   - Zone resources: **Include / Specific zone / nkflow.tech**.
   - Create it and copy it. It's shown once.
2. **The account and zone IDs.** Cloudflare → your domain's **Overview** page, right-hand side: **Account ID** and
   **Zone ID**.
3. **On the VPS:**

   ```
   cd /opt/nkflow
   read -rsp "API token: " V; echo; sed -i "s|^CONTROL_CLOUDFLARE_API_TOKEN=.*|CONTROL_CLOUDFLARE_API_TOKEN=$V|" .env; unset V
   nano .env   # CONTROL_CLOUDFLARE_ACCOUNT_ID, CONTROL_CLOUDFLARE_ZONE_ID, CONTROL_SHOP_DOMAIN=nkflow.tech
   docker compose up -d control
   docker compose logs control | grep "remote addresses"
   ```

   The log says `remote addresses on`.

Shops need version 1.4.0 or later: an older shop server has no `cloudflared` and gets no address. If the token is
wrong, the console logs `remote address not made` with Cloudflare's reason, and tries again every 10 minutes.

## What's on the VPS

| Path in `/opt/nkflow` | What |
|---|---|
| `.env` | settings and secrets (root only) |
| `shops/<name>.env`, `shops/<name>.yml` | each hosted shop's settings and container |
| `web/pos`, `web/inventory` | the web apps every hosted shop hands out |
| `backups/` | nightly database dumps |
| `secrets/`, `downloads/` | the Firebase key; the installer and APKs for the Get NK Flow page |

Idle, a hosted shop's server uses about 8 MB of memory and the console about 6 MB, and Postgres about 70 MB in all
(measured with one shop). Busy shops use more, mostly in Postgres.

## Still to do

- An outside uptime check (for example UptimeRobot) on `https://console.yourdomain/healthz` and each shop's
  `/healthz`, so you hear about it if the VPS itself goes down.
