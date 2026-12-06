import Link from "next/link";

export const metadata = { title: "How the game works — INR Trading Game" };

const Section = ({ title, children }: { title: string; children: React.ReactNode }) => (
  <section className="card space-y-2 p-5 text-sm leading-relaxed">
    <h2 className="text-base font-semibold">{title}</h2>
    {children}
  </section>
);

export default function RulesPage() {
  return (
    <main className="mx-auto w-full max-w-3xl space-y-5 px-6 py-12">
      <Link href="/" className="text-sm text-muted">← Home</Link>
      <h1 className="text-3xl font-semibold">How the game works</h1>
      <p className="text-muted">
        Everything here is <strong className="text-foreground">game money, not real</strong>. Nothing
        can be bought, deposited, won or withdrawn. The game shows prices and your own results; it
        never tells you what to buy or sell.
      </p>

      <Section title="Money and seasons">
        <p>Each monthly season you get ₹1,000 of game money once. You cannot buy more.</p>
        <p>
          Your score is your <strong>net worth</strong>: cash + holdings at the latest stored price −
          debt. At the end of the month the season closes, the leaderboard is frozen, badges are
          awarded, and everyone starts again with ₹1,000. Badges and titles have no cash value.
        </p>
      </Section>

      <Section title="Trading">
        <p>
          Prices are real crypto prices in INR, fetched by the server. Orders fill at the stored
          price, never at a price your browser sends. If the stored price is more than a few minutes
          old, orders wait for a fresh one.
        </p>
        <p>Every trade costs a 0.1% simulated fee, so buying and selling quickly has a cost.</p>
      </Section>

      <Section title="A short lesson on borrowing and leverage">
        <p>
          Borrowing lets you hold more than your own money buys. That makes gains bigger — and losses
          too. Suppose you have ₹1,000 and borrow ₹1,000 for 10 days to buy ₹2,000 of a coin:
        </p>
        <ul className="list-disc space-y-1 pl-5">
          <li>If the price rises 10%, your holdings are worth ₹2,200. After paying back about ₹1,017 (principal plus interest), you have about ₹1,183: an 18% gain on your ₹1,000.</li>
          <li>If the price falls 10%, your holdings are worth ₹1,800. After repaying the same ₹1,017, you have about ₹783: a 22% loss.</li>
          <li>If the price falls 50%, your holdings are worth ₹1,000 and you still owe about ₹1,017. Your net worth is below zero: you are bankrupt and your season ends.</li>
        </ul>
        <p>
          Interest is charged every day the loan is open. Daily rates look small, but 0.3% a day is
          about 198% a year — the loan screen always shows the effective annual rate and the total
          you will repay before you confirm.
        </p>
      </Section>

      <Section title="EMIs, missed payments and liquidation">
        <p>
          Most loans are repaid by a daily EMI taken automatically from your cash. If there is not
          enough cash, the payment is missed: you get a warning, and if it is still unpaid after the
          grace period, the game sells your largest holdings at the stored price (with the usual fee)
          until the overdue amount is covered. Short lump-sum loans that are late charge double
          interest each day, then are covered the same way.
        </p>
        <p>
          After a liquidation you cannot borrow for 48 hours. You can take at most two new loans a
          day, and your total debt can never exceed twice your net worth.
        </p>
      </Section>

      <Section title="Trust level">
        <p>
          Your first loans are capped at ₹1,000. Each loan repaid with no missed payment raises your
          trust level by one, which raises your cap by ₹1,000. A liquidation lowers it; going bankrupt
          resets it to 1 for the next season.
        </p>
      </Section>

      <Section title="Privacy">
        <p>
          We keep only your email, display name, your 18+ confirmation and your game activity. You
          can delete your account and all its data at any time from the Account page.
        </p>
      </Section>
    </main>
  );
}
