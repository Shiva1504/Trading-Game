import { formatInr, toNum } from "@/lib/format";

type Props = {
  value: number | string | null | undefined;
  /** Colour gains green and losses red. */
  signed?: boolean;
  /** Short label for dense tables; full label everywhere else. */
  compact?: boolean;
  className?: string;
};

/**
 * Every game-money amount renders through this component so the
 * "game money, not real" label is never missing.
 */
export function Money({ value, signed, compact, className = "" }: Props) {
  const n = toNum(value);
  const tone = signed ? (n > 0 ? "text-gain" : n < 0 ? "text-loss" : "") : "";
  const text = signed && n > 0 ? `+${formatInr(n)}` : formatInr(n);
  return (
    <span className={`inline-flex items-baseline gap-1.5 whitespace-nowrap ${className}`}>
      <span className={`num ${tone}`}>{text}</span>
      <GameMoneyTag compact={compact} />
    </span>
  );
}

export function GameMoneyTag({ compact }: { compact?: boolean }) {
  return (
    <span
      className="rounded border border-accent/30 bg-accent/10 px-1.5 py-px text-[10px] font-medium leading-none text-accent"
      title="Game money, not real. It cannot be bought, sold or withdrawn."
    >
      {compact ? "game" : "game money, not real"}
    </span>
  );
}
