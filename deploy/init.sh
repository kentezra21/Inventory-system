#!/usr/bin/env bash
# Creates .env from .env.example with random secrets, and the folders the
# stack uses. Run once on the VPS, then fill in the rest of .env.
set -euo pipefail
cd "$(dirname "$0")"

if [ -f .env ]; then
  echo "init: .env already exists; leaving it alone." >&2
  exit 1
fi
umask 077
sed -e "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$(openssl rand -hex 24)/" \
    -e "s/^CONTROL_JWT_SECRET=.*/CONTROL_JWT_SECRET=$(openssl rand -hex 32)/" \
    .env.example > .env

mkdir -p shops backups secrets
umask 022
mkdir -p web downloads
# The server containers run as the distroless "nonroot" user (65532): it
# must be able to read the Firebase key in secrets/.
chown 65532:65532 secrets 2>/dev/null || true

echo "Created .env with new database and console secrets."
echo "Now fill in DOMAIN, CONTROL_DEV_EMAIL, CONTROL_DEV_PASSWORD, CONTROL_CORS_ORIGINS and TUNNEL_TOKEN:"
echo "  nano .env"
