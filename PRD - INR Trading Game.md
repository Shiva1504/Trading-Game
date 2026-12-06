# PRD - INR Trading Game

Dec 6, 2026 · @dasari sambasiva naidu

## Overview

A web game where adult players in India start with ₹1,000 of game money, trade real-priced crypto (Indian stocks later), and can borrow game money from an in-game bank with daily interest and EMI. Every rupee in it is virtual: nothing is deposited, bought, won or withdrawn.

**Problem.** Beginners learn about markets, leverage and debt only when real money is at risk. There is no safe place to practise borrowing to trade and see what a missed repayment does.

**Goals**

1. Let a new player place a first trade within one session.
2. Teach risk through consequences: losses, interest, margin calls and liquidation.
3. Stay a social game under India's online gaming law, with no stakes and no prizes of value.
4. Ship an MVP in about eight weeks that costs little to run.

**Non-goals**

- Real-money deposits, withdrawals, prizes or paid game currency.
- Investment advice, tips or buy and sell signals.
- Real lending of any kind.

**Success metrics** (targets are set after the first beta)

| Metric | Why it matters |
| --- | --- |
| Share of new players who place a first trade in session one | The game is understandable |
| Day-7 return rate | The game is worth coming back to |
| Share of loans repaid on time | Borrowing is a decision, not free money |
| Share of players who go bankrupt in a season | Tuning signal: too high means too punishing |
| Legal or safety incidents | Must stay at zero |

## Users and scope

**Primary player.** An adult (18+) in India, often a student or early-career worker, curious about markets and wanting to practise without risking money.

**Secondary player.** A friend group that wants a private season to compete in.

| Area | MVP (about 8 weeks) | Phase 2 | Not planned |
| --- | --- | --- | --- |
| Accounts | Email login, 18+ confirmation | Private friend leagues | Real identity or KYC |
| Instruments | Crypto | Indian stocks and ETFs through a licensed data vendor | Derivatives, options |
| Orders | Market buy and sell | Limit and stop orders, leverage | Real broker connection |
| Bank | Loans, daily interest, EMI, trust level, liquidation | Credit-score screen, loan history charts | Real-money lending |
| Competition | Monthly season and leaderboard with badges | Friend leagues, achievements | Cash or prize rewards |
| Predictions | None | Capped up/down prediction rounds, only if reviewed again | Betting with borrowed money |

## Functional requirements

P0 means required for the MVP; P1 means phase 2.

| ID | Area | Requirement | Priority |
| --- | --- | --- | --- |
| FR-1 | Accounts | Sign up and log in with email; verify the email before playing | P0 |
| FR-2 | Accounts | Confirm the player is 18 or older and show a "game money, not real" notice at signup | P0 |
| FR-3 | Accounts | Credit ₹1,000 game cash once per account per season | P0 |
| FR-4 | Trading | Portfolio screen: cash, holdings, debt and net worth | P0 |
| FR-5 | Trading | Market buy and sell with fractional units, filled at the server's stored price | P0 |
| FR-6 | Trading | Small simulated fee on each trade | P0 |
| FR-7 | Trading | Reject an order when the stored price is older than the allowed age | P0 |
| FR-8 | Trading | Price chart per instrument, showing the price time and any data delay | P0 |
| FR-9 | Trading | Order history for each player | P0 |
| FR-10 | Bank | Loan screen shows total interest, total repayable and effective annual rate before the player confirms | P0 |
| FR-11 | Bank | Interest accrues once a day on the outstanding balance | P0 |
| FR-12 | Bank | EMI schedule with automatic daily deduction | P0 |
| FR-13 | Bank | Early repayment, with interest charged only to the repayment date | P0 |
| FR-14 | Bank | Missed EMI gives a warning, then automatic liquidation of holdings | P0 |
| FR-15 | Bank | Trust level that raises the loan cap with on-time repayments | P0 |
| FR-16 | Bank | Total debt capped at 2x net worth | P0 |
| FR-17 | Seasons | Monthly season with a reset and a net-worth leaderboard | P0 |
| FR-18 | Seasons | Badges and titles, with no cash value | P0 |
| FR-19 | Seasons | Post-season report showing what each decision cost | P1 |
| FR-20 | Safety | Cool-down after a liquidation and a daily limit on new loans | P0 |
| FR-21 | Trading | Limit and stop orders; optional 2x to 5x leverage | P1 |
| FR-22 | Admin | Pause trading in an instrument; view and audit the ledger | P0 |
| FR-23 | Social | Private friend leagues | P1 |

## Game rules and numbers

All numbers are starting values to tune in playtests. They are game settings, not real lending rates, and must not be copied into any real-money product.

**Loan tiers**

| Loan | Term | Daily rate | Repayment | If late |
| --- | --- | --- | --- | --- |
| Overnight | 1 day | 0.50% | Lump sum | Penalty rate 2x per day |
| Short | 2 to 7 days | 0.40% | Lump sum or daily EMI | Penalty rate 2x per day |
| Standard | 8 to 30 days | 0.30% | Daily EMI | Warning, then liquidation |
| Long | 31 to 90 days | 0.25% | Daily EMI | Warning, then liquidation |

Interest is charged on the actual days a loan is outstanding. Repaying early lowers the cost; repaying late adds the penalty rate.

**Daily EMI** (reducing balance), with principal P, daily rate r and number of days n:

```latex
EMI = \frac{P \, r \, (1+r)^{n}}{(1+r)^{n} - 1}
```

**Other rules**

- **Loan cap:** the first loan is at most the starting ₹1,000. The cap rises with trust level. Total debt never exceeds 2x net worth.
- **Interest run:** accrues once a day at a fixed time in Indian Standard Time.
- **Liquidation:** after a missed EMI and a warning, the system sells the largest holding first until the overdue amount is covered, at the stored price, with the usual fee.
- **Bankruptcy:** net worth at or below zero ends the player's season. The next season starts at trust level 1.
- **Trading fee:** 0.1% per trade to start.
- **Leverage (phase 2):** 2x to 5x, closed automatically when losses reach the margin.
- **Net worth:** cash + holdings at stored prices - debt. This is the only leaderboard measure.

## Legal, safety and privacy requirements

The game must stay an "online social game" under the [Promotion and Regulation of Online Gaming Act, 2025](https://www.indiacode.nic.in/bitstream/123456789/22148/1/a2025-32.pdf): no staking of money or other stakes, and offered solely for entertainment, recreation or skill development. "Other stakes" include credits, coins or tokens, real or virtual, that are bought with money. Offering an online money game carries up to 3 years in prison and a fine up to ₹1 crore. This is a reading of the statute, not legal advice.

**Hard rules (release blockers)**

- No sale of game money, directly or indirectly, and nothing sold that adds to a player's game money or trading advantage.
- No cash, vouchers or other prizes with value; rewards are badges and titles only.
- No deposits, withdrawals or real payments between players and the game.
- No real lending: the bank lends game money only. Real-rupee lending would fall under RBI's [Digital Lending Directions](https://www.rbi.org.in/SCRIPTS/BS_ViewMasDirections.aspx?id=12848) and needs a licensed lender.
- A lawyer reviews the finished game and signs off before public launch.

**Safety requirements**

- "Game money, not real" shown beside every balance.
- 18+ confirmation at signup.
- No advice: the game shows prices and a player's own results, never what to buy.
- Loan caps, a cool-down after liquidation and a daily limit on new loans.
- No manipulative notifications about due loans or lost streaks.

**Privacy requirements**

- Collect only email and a display name; no bank, card or identity documents.
- Players can delete their account and its data.
- Confirm data-protection duties and whether showing real stock prices triggers any SEBI rule with a lawyer before adding stocks.

## Technical design

Next.js serves the screens and server routes; Supabase provides Postgres and login. The browser reads only its own data and never writes balances: every money change goes through server code in one database transaction.

**Data model**

| Table | Holds |
| --- | --- |
| profiles | Display name, 18+ confirmation, trust level |
| seasons | Start and end dates, status |
| accounts | One per player per season: cash balance, bankrupt flag |
| instruments | Symbol, name, type (crypto now, stock later), trading status |
| prices | Instrument, price in INR, source, fetched time |
| orders | Player, instrument, side, quantity, fill price, fee, time |
| holdings | Player, instrument, quantity |
| ledger\_entries | Append-only record of every change to cash and debt: type, amount, reference, time |
| loans | Principal, term, daily rate, status, due date |
| loan\_schedule | One row per EMI date with amount and paid status |
| badges | Awarded titles, with no cash value |

**Security**

- Row-level security on every table, so a player can only read their own rows.
- Writes go only through database functions or server routes that use the service key. The service key never reaches the browser.
- Fill prices come from the prices table, never from the request.
- A nightly audit job checks that each account's balance equals the sum of its ledger entries and flags any mismatch.

**Scheduled jobs**

| Job | What it does |
| --- | --- |
| Price fetch | Gets prices from the data provider and stores them with a time |
| Daily interest and EMI | Accrues interest and takes due EMIs |
| Liquidation | Handles missed EMIs after the warning |
| Season rollover | Closes the season, awards badges and opens the next one |

**Hosting and cost**

- Supabase Free gives [500 MB per project, 2 active projects, and a pause after a week of inactivity](https://supabase.com/pricing); automatic backups are not included. Pro starts at $25 a month.
- Vercel's Hobby plan is [restricted to non-commercial personal use](https://vercel.com/docs/limits/fair-use-guidelines#commercial-usage). Its cron limits are tight, so run the jobs from Supabase or an external scheduler and confirm the current limits.
- Plan: build and test on the free plans, then budget for Supabase Pro before a public launch. Export the database weekly while on the free plan.

## Release plan, risks and open questions

**Milestones** (about eight weeks for one developer working with Claude)

1. **Weeks 1 to 2:** accounts, ledger, price fetch with a stored copy, buy and sell screen.
2. **Weeks 3 to 4:** portfolio, net worth, order history, charts, fees.
3. **Weeks 5 to 6:** bank with loans, daily interest, EMI, trust level, liquidation and the cost screen.
4. **Week 7:** seasons, leaderboard, badges.
5. **Week 8:** legal review, load and abuse tests, labelling pass. Gate: a lawyer signs off before public launch.
6. **Phase 2:** Indian stocks through a licensed vendor, limit and stop orders, leverage, friend leagues.

**Risks**

| Risk | Mitigation |
| --- | --- |
| The game is judged an online money game | No sale of game money, no prizes of value, lawyer sign-off, check social-game registration |
| A ledger bug creates or destroys game money | One transaction per money change, append-only ledger, nightly balance audit |
| Free database pauses or fills up | Weekly export; move to Supabase Pro before launch |
| Stock data licensing is costly | Launch crypto-only; add stocks after the license is signed |
| Price provider limits or outages | One server-side fetch shared by all players; refuse orders on stale prices |
| Players treat the game as real advice | "Game money" labels, no tips, a short lesson on leverage |

**Open questions**

- Which coins are available at launch?
- Will the game show ads or sell anything? That changes the Vercel plan and needs a fresh legal check.
- Which INR price source will be used for crypto?
- Should the game apply for social-game registration under the Act?
- What is the game's name and brand?

## Sources

- [Promotion and Regulation of Online Gaming Act, 2025 (India Code)](https://www.indiacode.nic.in/bitstream/123456789/22148/1/a2025-32.pdf)
- [RBI Digital Lending Directions, 2025](https://www.rbi.org.in/SCRIPTS/BS_ViewMasDirections.aspx?id=12848)
- [Supabase pricing](https://supabase.com/pricing)
- [Vercel fair use guidelines, commercial usage](https://vercel.com/docs/limits/fair-use-guidelines)
- [NSE 15-minute delayed data tariff](https://nsearchives.nseindia.com/web/sites/default/files/inline-files/Download15mindelayeddatatariff.pdf)
- [CoinGecko API pricing](https://www.coingecko.com/en/api/pricing)

The Act's text was opened; the vendor pricing figures come from search results, so confirm them before budgeting.
