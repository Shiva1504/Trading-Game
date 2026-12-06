#!/usr/bin/env bash
# Fires parallel buy orders from one player: the account row lock must let through only
# as many as the cash covers, and the ledger must still balance.
set -euo pipefail
DB=${TEST_DB:-trading_game_test}
UID_RACE=00000000-0000-0000-0000-0000000000aa
psql -q -o /dev/null -v ON_ERROR_STOP=1 -d "$DB" <<SQL
select test.new_player('$UID_RACE', 'Racer');
select test.set_price('SOL', 10000);
SQL
OUT=$(mktemp -d)
for i in $(seq 1 8); do
  psql -q -At -d "$DB" -c "select test.as_user('$UID_RACE'); select (public.place_order((select id from public.instruments where symbol='SOL'), 'buy', null, 400)).id;" \
    >"$OUT/$i.out" 2>"$OUT/$i.err" &
done
wait
OK=$(grep -l -E '^[0-9]+$' "$OUT"/*.out | wc -l | tr -d ' ')
FAIL=$(grep -l "Not enough game cash" "$OUT"/*.err | wc -l | tr -d ' ')
rm -rf "$OUT"
echo "parallel buys: $OK filled, $FAIL refused"
[ "$OK" = 2 ] && [ "$FAIL" = 6 ] || { echo "race test failed"; exit 1; }
psql -q -o /dev/null -v ON_ERROR_STOP=1 -d "$DB" <<SQL
do \$\$ begin
  assert (select cash from public.accounts a where a.user_id = '$UID_RACE') = 1000 - 2 * 400.40, 'cash after race';
end \$\$;
select test.ledger_ok();
SQL
