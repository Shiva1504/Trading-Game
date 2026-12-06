# INR Trading Game

A web game where adults in India start each season with ₹1,000 of **game money** and trade
real-priced crypto. Nothing is real: no deposits, purchases, prizes or withdrawals.
See `PRD - INR Trading Game.md` for the full product spec.

Stack: Next.js 16 (App Router) + Supabase (Postgres, Auth). Every money change happens in a
Postgres function inside one transaction; the browser only reads its own rows.

## Setup

1. `npm install`
2. Create a Supabase project (or run `npx supabase start`, which needs Docker running).
3. Apply the migrations: `npx supabase db push` (hosted) or `npx supabase db reset` (local).
4. In Supabase Auth settings, turn on **Confirm email** and add
   `<site-url>/auth/confirm` to the redirect URLs.
5. `cp .env.example .env.local` and fill in the keys.
6. `npm run dev`, then open http://localhost:3000.

## Scheduled jobs

Jobs are HTTP routes guarded by `Authorization: Bearer $CRON_SECRET`. Call them from an
external scheduler (or Supabase `pg_cron` + `pg_net`):

| Route | Schedule | What it does |
| --- | --- | --- |
| `GET /api/cron/prices` | every 1–2 minutes | Fetches INR prices from CoinGecko and stores them |
| `GET /api/cron/bank` | daily, 00:05 IST | Accrues interest, collects EMIs, warns, liquidates overdue loans |
| `GET /api/cron/maintenance` | daily, 00:01 IST | Season rollover + badges, ledger audit, prunes prices older than 35 days |

When `pg_cron` is available (Supabase), the bank migration also schedules
`run_daily_bank()` at 00:05 IST and `run_liquidations()` hourly inside the database, so the
bank route is only a fallback. Every job is safe to re-run: interest is keyed by loan and day.

Orders are refused when the stored price is older than `max_price_age_seconds` (default 300).

```bash
curl -H "Authorization: Bearer $CRON_SECRET" http://localhost:3000/api/cron/prices
```

## Bank rules (game settings, not real rates)

- Tiers: overnight (1 day, 0.50%/day), short (2–7, 0.40%), standard (8–30, 0.30%), long (31–90, 0.25%).
- Interest is charged for each IST day a loan is outstanding (at least one day), on the
  reducing balance. Daily EMI = P·r·(1+r)^n / ((1+r)^n − 1), rounded up to the paisa; the last
  instalment is whatever is left.
- Missed EMI (standard/long): warning, then after `liquidation_grace_hours` the largest
  holdings are sold until the overdue amount is covered.
- Late lump sum (overnight/short): penalty rate (2×) per day; after
  `late_lump_days_to_liquidation` days the holdings are sold to cover it.
- Debt cap = trust level × ₹1,000, and total debt ≤ 2× net worth. Trust +1 per loan repaid
  with no missed payment, −2 on liquidation, reset to 1 on bankruptcy.
- Cool-down of 48 h after a liquidation and at most 2 new loans per IST day.
- Net worth ≤ 0 with debt outstanding = bankrupt: the season ends for that player.

## Seasons, leaderboard and badges

Each season is one IST calendar month. Rollover records every player's final net worth and
rank, awards badges (Season Champion, Podium Finish, Top 10%, Disciplined Borrower, Debt-free
Gain, Survivor), closes the season's accounts and loans, and opens the next season, where each
player gets a fresh ₹1,000 on first visit. Trust level carries over (reset to 1 after bankruptcy).
Badges and titles have no cash value.

## Admin

Make a player an admin in SQL (there is deliberately no UI for this):

```sql
update public.profiles set is_admin = true where id = '<auth user id>';
```

The `/admin` page can pause or resume trading per instrument, run the ledger audit, and view
any player's ledger. Every admin action is logged in `admin_actions`.

## Game settings

Tunable numbers live in the `game_settings` table (fee rate, starting cash, max price age, …).

## Database tests

The SQL tests run against any disposable local Postgres (no Docker needed). They load a
small stand-in for Supabase's `auth` schema and roles (`scripts/db/shim.sql`), apply every
migration, then run `scripts/db/test_*.sql`.

```bash
initdb -D /tmp/pgtest -U postgres --auth=trust
pg_ctl -D /tmp/pgtest -o "-p 54329" start
PGHOST=localhost PGPORT=54329 PGUSER=postgres npm run db:test
```

## Security model

- Row-level security on every table; players can read only their own rows.
- Players have no INSERT/UPDATE/DELETE rights on any table. Writes go through
  `SECURITY DEFINER` functions that use `auth.uid()` and never take a user id.
- Job and internal functions are not executable by `anon` or `authenticated`.
- Fill prices come from the `prices` table, never from the request.
- `ledger_entries` is append-only (trigger + revoked rights). Cash and debt change only
  through `_post_ledger`, which writes the ledger row and the balance together.
- The service-role key is used only in server code (`src/lib/supabase/admin.ts`).

The suite also includes a schema-wide security sweep (`test_5_security.sql`: RLS on every
table, no client write grants, an allow-list of client-callable functions, pinned
`search_path` on definer functions) and a race test (`race.sh`: parallel orders cannot spend
the same cash twice).

## Launch gate (release blockers from the PRD)

Do not launch publicly until every item is checked:

- [ ] A lawyer has reviewed the finished game and signed off (Online Gaming Act 2025 social-game
      status, data-protection duties, SEBI question before adding stocks).
- [ ] Nothing sells game money or any trading advantage; no ads or sales without a fresh legal check.
- [ ] No cash, vouchers or prizes of value — rewards are badges and titles only.
- [ ] No deposits, withdrawals or payments of any kind.
- [ ] Supabase on the Pro plan (backups), or a weekly export while on the free plan.
- [ ] Email confirmation enabled in Supabase Auth; `CRON_SECRET` set; jobs scheduled.
- [ ] Load test against a staging project.

## Open questions (from the PRD)

- Which coins at launch? (Seeded: BTC, ETH, SOL, XRP, BNB, DOGE, ADA, LTC.)
- Which INR price source? (Implemented: CoinGecko `simple/price`, `vs_currencies=inr`.)
- Final game name and brand ("INR Trading Game" is a working title).
- Ads or sales? Changes the Vercel plan and needs a fresh legal check.
- Apply for social-game registration under the Act?

## Not built yet (PRD phase 2)

Indian stocks/ETFs via a licensed vendor, limit and stop orders, leverage, private friend
leagues, post-season cost report (FR-19), credit-score screen and loan history charts.
