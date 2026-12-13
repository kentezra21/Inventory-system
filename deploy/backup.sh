#!/usr/bin/env bash
# Backs up the console's database and every hosted shop's to
# backups/<date>/<database>.dump, keeps BACKUP_KEEP_DAYS days of them, and
# copies them off the VPS when BACKUP_RCLONE_REMOTE is set. Run nightly from
# cron (docs/hosting.md), or by hand at any time.
#
# Restore one shop (stop it first: docker compose stop shop-<name>):
#   docker compose exec -T postgres pg_restore -U nkflow --clean --if-exists \
#     -d shop_<name> < backups/<date>/shop_<name>.dump
set -euo pipefail
cd "$(dirname "$0")"

setting() { grep -E "^$1=" .env | tail -n 1 | cut -d= -f2- | sed -e "s/^[\"']//" -e "s/[\"']\$//"; }
keep=$(setting BACKUP_KEEP_DAYS)
keep=${keep:-14}
remote=$(setting BACKUP_RCLONE_REMOTE)

stamp=$(date -u +%Y-%m-%d-%H%M)
dir=backups/$stamp
umask 077
mkdir -p "$dir"

dbs=$(docker compose exec -T postgres psql -U nkflow -d postgres -Atc \
  "SELECT datname FROM pg_database WHERE datname = 'nkflow_control' OR datname LIKE 'shop\\_%' ORDER BY 1")
[ -n "$dbs" ] || { echo "backup: no databases found" >&2; exit 1; }
for db in $dbs; do
  docker compose exec -T postgres pg_dump -U nkflow -Fc "$db" > "$dir/$db.dump.part"
  mv "$dir/$db.dump.part" "$dir/$db.dump"
  echo "backed up $db ($(du -h "$dir/$db.dump" | cut -f1))"
done

find backups -mindepth 1 -maxdepth 1 -type d -mtime +"$keep" -exec rm -rf {} +

if [ -n "$remote" ]; then
  rclone copy "$dir" "$remote/$stamp"
  echo "copied to $remote/$stamp"
fi
echo "done: $dir"
