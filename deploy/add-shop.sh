#!/usr/bin/env bash
# Adds a hosted shop: its own database and database user, its own secrets
# and its own server container, then starts it with the owner's account.
# Run on the VPS, in this folder:
#
#   ./add-shop.sh <name> <owner email> "<owner name>" [time zone]
#
# The shop opens at https://<name>.<DOMAIN>. <name> is lowercase letters,
# digits and dashes. The owner's password is asked for (8 characters or
# more), or read from OWNER_PASSWORD.
set -euo pipefail
cd "$(dirname "$0")"

die() { echo "add-shop: $*" >&2; exit 1; }
# setting KEY: a value from .env, without quotes.
setting() { grep -E "^$1=" .env | tail -n 1 | cut -d= -f2- | sed -e "s/^[\"']//" -e "s/[\"']\$//"; }

[ $# -ge 3 ] || die 'usage: ./add-shop.sh <name> <owner email> "<owner name>" [time zone]'
name=$1 email=$2 owner=${3//\'/’}
[ -f .env ] || die "no .env: run ./init.sh first"
[[ $name =~ ^[a-z0-9]([a-z0-9-]{0,28}[a-z0-9])?$ ]] ||
  die "the name is lowercase letters, digits and dashes, up to 30, like mama-duka"
[[ $email == *@*.* && $email != *[[:space:]\']* ]] || die "that email doesn't look right: $email"
[ -n "$owner" ] || die "give the owner's name"
domain=$(setting DOMAIN)
[ -n "$domain" ] && [ "$domain" != example.com ] || die "set DOMAIN in .env"
zone=${4:-$(setting SHOP_TIMEZONE)}
zone=${zone:-Africa/Nairobi}
if [ -d /usr/share/zoneinfo ] && [ ! -f "/usr/share/zoneinfo/$zone" ]; then
  die "unknown time zone $zone (like Africa/Nairobi or Africa/Lusaka)"
fi

service=shop-$name
db=shop_${name//-/_}
file=shops/$name.yml
envfile=shops/$name.env
[ ! -e "$file" ] || die "shop $name already exists ($file)"

password=${OWNER_PASSWORD:-}
if [ -z "$password" ]; then
  read -rsp "The owner's password (8 characters or more): " password; echo
  read -rsp "The same password again: " again; echo
  [ "$password" = "$again" ] || die "the passwords don't match"
fi
[ ${#password} -ge 8 ] || die "the password needs 8 characters or more"
[[ $password != *\'* ]] || die "the password can't contain the ' character"

url=https://$name.$domain
dbpass=$(openssl rand -hex 24)

echo "==> Creating the database $db"
docker compose up -d --wait postgres >/dev/null
# Each shop has its own database user, which can't open other shops' or the
# console's databases.
docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -q -U nkflow -d postgres <<SQL
CREATE ROLE "$db" LOGIN PASSWORD '$dbpass';
CREATE DATABASE "$db" OWNER "$db";
REVOKE ALL ON DATABASE "$db" FROM PUBLIC;
SQL
docker compose exec -T postgres psql -q -U nkflow -d postgres \
  -c 'REVOKE ALL ON DATABASE nkflow_control FROM PUBLIC' >/dev/null 2>&1 || true

echo "==> Writing $envfile and $file"
mkdir -p shops
umask 077
# Values in single quotes are taken as they are: a password may contain $.
cat > "$envfile" <<EOF
# Hosted shop $name ($url), added $(date -u +%F).
# After changing this file: docker compose up -d $service
APP_ENV=production
HTTP_ADDR=:8080
DATABASE_URL=postgres://$db:$dbpass@postgres:5432/$db?sslmode=disable
JWT_SECRET=$(openssl rand -hex 32)
CONTROL_URL=http://control:8090
PUBLIC_URL=$url
CORS_ORIGINS=$url
TRUSTED_IP_HEADER=CF-Connecting-IP
WEB_DIR=/web
SHOP_TIMEZONE=$zone
GOMEMLIMIT=200MiB
SEED_OWNER_EMAIL='$email'
SEED_OWNER_NAME='$owner'
SEED_OWNER_PASSWORD='$password'
EOF
umask 022
cat > "$file" <<EOF
# Hosted shop $name ($url), added by add-shop.sh on $(date -u +%F).
services:
  $service:
    image: nkflow-backend:local
    restart: unless-stopped
    depends_on:
      postgres: { condition: service_healthy }
      control: { condition: service_started }
    env_file: [shops/$name.env]
    environment:
      APP_VERSION: \${NKFLOW_VERSION:-dev}
    volumes:
      - ./web:/web:ro
    mem_limit: 256m
    logging:
      driver: json-file
      options: { max-size: "10m", max-file: "3" }
EOF

files=$(setting COMPOSE_FILE)
files=${files:-docker-compose.yml}
if grep -q '^COMPOSE_FILE=' .env; then
  sed -i "s#^COMPOSE_FILE=.*#COMPOSE_FILE=$files:$file#" .env
else
  echo "COMPOSE_FILE=$files:$file" >> .env
fi

echo "==> Starting $service"
docker compose up -d "$service"
started=
for _ in $(seq 90); do
  if docker compose logs "$service" 2>/dev/null | grep -q '"msg":"listening"'; then started=1; break; fi
  sleep 1
done
if [ -z "$started" ]; then
  docker compose logs --tail 30 "$service" >&2 || true
  die "$service didn't start; see its log above. Fix it, then: docker compose up -d $service"
fi
# The owner's account exists now; the password needn't stay on disk.
sed -i '/^SEED_OWNER_PASSWORD=/d' "$envfile"
[ -f web/pos/index.html ] || echo "Note: no web apps in web/ yet. Run deploy/publish.ps1 from your PC to send them."

cat <<EOF

$name is running. Next:
  1. Cloudflare -> Zero Trust -> Networks -> Tunnels -> your tunnel -> Public hostname -> Add:
       Subdomain $name, domain $domain, path empty, service http://$service:8080
  2. NK Flow Console -> Shops -> Add shop, and send the owner the sign-up code.
  3. The owner opens $url/inventory/ (or the Android app, shop server $url),
     signs in as $email with their password, and enters the code.
EOF
