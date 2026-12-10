#!/usr/bin/env bash
# One-off PostgreSQL migration: dump the source database and restore it into the target.
#
# Usage:
#   SOURCE_DATABASE_URL='<old Railway Postgres DATABASE_PUBLIC_URL>' \
#   TARGET_DATABASE_URL='<Render chitchain-db External Database URL>' \
#     scripts/migrate-db.sh [dump-file]
#
# The dump is taken BEFORE anything is touched and kept on disk. The restore replaces
# target data (--clean --if-exists), so the confirmation prompt matters. Never commit
# the dump file or either URL. The source database is only read, never modified.
set -euo pipefail

: "${SOURCE_DATABASE_URL:?set SOURCE_DATABASE_URL (source Postgres public connection string)}"
: "${TARGET_DATABASE_URL:?set TARGET_DATABASE_URL (target Postgres external connection string)}"

DUMP="${1:-/tmp/chitchain-$(date +%Y%m%d%H%M%S).dump}"
TABLES="events agent_logs mandates risk_cache demo_skip demo_circles meta users auth_nonces sessions circle_meta circle_invites audit_log support_tickets bid_agents agent_events"

echo "[migrate-db] dumping source -> $DUMP"
pg_dump --format=custom --no-owner --no-acl --dbname="$SOURCE_DATABASE_URL" --file="$DUMP"
echo "[migrate-db] dump tables: $(pg_restore --list "$DUMP" | grep -c 'TABLE DATA' || true)"

counts() {
  local url="$1" label="$2"
  echo "[migrate-db] $label row counts:"
  for t in $TABLES; do
    printf '  %-18s %s\n' "$t" "$(psql "$url" -tAc "SELECT count(*) FROM \"$t\"" 2>/dev/null || echo 'MISSING TABLE')"
  done
}

counts "$SOURCE_DATABASE_URL" "source (before)"

echo "[migrate-db] restoring into the target replaces ALL target data."
read -r -p "Type RESTORE to continue: " CONFIRM
[ "$CONFIRM" = "RESTORE" ] || { echo "[migrate-db] aborted; dump kept at $DUMP"; exit 1; }

pg_restore --clean --if-exists --no-owner --no-acl --dbname="$TARGET_DATABASE_URL" "$DUMP"
echo "[migrate-db] restore complete. Verifying:"
counts "$TARGET_DATABASE_URL" "target (after)"
echo "[migrate-db] compare with the source counts above, then smoke-test Prisma (cd backend && npm run db:smoke)."
echo "[migrate-db] dump kept at $DUMP — back it up somewhere private, never commit it."
