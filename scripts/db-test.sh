#!/usr/bin/env bash
# Applies the migrations to a throwaway database on a plain local Postgres and runs
# the SQL tests. Needs PGHOST/PGPORT pointing at a disposable server (superuser).
set -euo pipefail
cd "$(dirname "$0")/.."
DB=${TEST_DB:-trading_game_test}
psql -q -v ON_ERROR_STOP=1 -d postgres -c "drop database if exists $DB" -c "create database $DB"
psql -q -v ON_ERROR_STOP=1 -d "$DB" -f scripts/db/shim.sql
for f in supabase/migrations/*.sql; do
  psql -q -o /dev/null -v ON_ERROR_STOP=1 -d "$DB" -f "$f"
done
# Numeric order, so test_10 runs after test_9.
for f in $(ls scripts/db/test_*.sql | sort -t_ -k2,2n); do
  echo "== $f"
  psql -q -o /dev/null -v ON_ERROR_STOP=1 -d "$DB" -f "$f"
done
echo "== scripts/db/race.sh"
TEST_DB=$DB bash scripts/db/race.sh
echo "All DB tests passed"
