#!/usr/bin/env bash
# Changes the password you sign in to the NK Flow Console with. Shops,
# licences and the signing key aren't touched. From your PC:
#
#   ssh -t root@nkflow-vps /opt/nkflow/reset-console-password.sh
#
# With more than one developer account, give the email as well.
set -euo pipefail
cd "$(dirname "$0")"

die() { echo "reset-console-password: $*" >&2; exit 1; }
sql() { docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -qAt -U nkflow -d nkflow_control; }
# quote TEXT: an SQL string literal.
quote() { printf "'%s'" "${1//\'/\'\'}"; }

email=${1:-}
if [ -z "$email" ]; then
  email=$(sql <<< "SELECT email FROM developers ORDER BY email")
  [ -n "$email" ] || die "there is no account yet: set CONTROL_DEV_EMAIL and CONTROL_DEV_PASSWORD in .env"
  [ "$(wc -l <<< "$email")" -eq 1 ] || die "more than one account; run it again with the email: $(tr '\n' ' ' <<< "$email")"
fi

echo "New console password for $email (nothing shows while you type)."
read -rsp "New password, 12 characters or more: " password; echo
read -rsp "The same password again: " again; echo
[ "$password" = "$again" ] || die "the passwords don't match; nothing changed"
[ ${#password} -ge 12 ] || die "use 12 characters or more; nothing changed"
[ "$(printf %s "$password" | wc -c)" -le 72 ] || die "use 72 characters or fewer; nothing changed"

# The same hash the console makes (bcrypt, cost 10).
changed=$(sql <<SQL
SET client_min_messages = warning;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
UPDATE developers SET password_hash = crypt($(quote "$password"), gen_salt('bf', 10))
WHERE lower(email) = lower($(quote "$email")) RETURNING 'changed';
SQL
)
[ "$changed" = changed ] || die "no account with the email $email; nothing changed"

# Clears the count of wrong sign-ins, which locks you out for 15 minutes.
docker compose restart control >/dev/null 2>&1
echo "Password changed. Sign in to the console as $email."
