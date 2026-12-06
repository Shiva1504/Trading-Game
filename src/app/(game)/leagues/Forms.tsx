"use client";

import { useActionState, useState, useTransition } from "react";
import { createLeague, joinLeague, leaveLeague, removeMember } from "./actions";

export function CreateLeagueForm() {
  const [state, action, pending] = useActionState(createLeague, undefined);
  return (
    <form action={action} className="space-y-3">
      <div>
        <label className="label" htmlFor="league-name">League name</label>
        <input id="league-name" name="name" className="input" maxLength={40} minLength={3} required placeholder="Hostel traders" />
      </div>
      {state?.error && <p className="text-sm text-loss" role="alert">{state.error}</p>}
      <button className="btn btn-primary w-full" disabled={pending}>{pending ? "Creating…" : "Create league"}</button>
    </form>
  );
}

export function JoinLeagueForm({ code = "" }: { code?: string }) {
  const [state, action, pending] = useActionState(joinLeague, undefined);
  return (
    <form action={action} className="space-y-3">
      <div>
        <label className="label" htmlFor="league-code">Invite code</label>
        <input
          id="league-code"
          name="code"
          className="input num uppercase tracking-wider"
          defaultValue={code}
          autoComplete="off"
          spellCheck={false}
          required
          placeholder="3FA9C-27B1E"
        />
      </div>
      {state?.error && <p className="text-sm text-loss" role="alert">{state.error}</p>}
      <button className="btn btn-ghost w-full" disabled={pending}>{pending ? "Joining…" : "Join league"}</button>
    </form>
  );
}

/** Invite code plus a link that opens the join page; copied with one tap. */
export function InviteBox({ code }: { code: string }) {
  const [copied, setCopied] = useState<"code" | "link" | null>(null);
  const pretty = `${code.slice(0, 5)}-${code.slice(5)}`;
  const copy = async (what: "code" | "link") => {
    const text = what === "code" ? pretty : `${window.location.origin}/leagues/join?code=${code}`;
    try {
      await navigator.clipboard.writeText(text);
      setCopied(what);
      setTimeout(() => setCopied(null), 1800);
    } catch {
      setCopied(null);
    }
  };
  return (
    <div className="flex flex-wrap items-center gap-2">
      <span className="num rounded-lg border border-dashed border-accent/50 bg-accent/10 px-3 py-1.5 text-lg font-semibold tracking-[0.12em] text-accent">
        {pretty}
      </span>
      <button type="button" className="btn btn-ghost min-h-0 px-3 py-1.5 text-xs" onClick={() => copy("code")}>
        {copied === "code" ? "Copied" : "Copy code"}
      </button>
      <button type="button" className="btn btn-ghost min-h-0 px-3 py-1.5 text-xs" onClick={() => copy("link")}>
        {copied === "link" ? "Copied" : "Copy invite link"}
      </button>
    </div>
  );
}

export function LeaveButton({ leagueId, owner }: { leagueId: number; owner: boolean }) {
  const [pending, start] = useTransition();
  const [error, setError] = useState<string | null>(null);
  return (
    <div>
      <button
        type="button"
        className="text-sm text-loss hover:underline disabled:opacity-50"
        disabled={pending}
        onClick={() => {
          const msg = owner
            ? "Leave this league? The longest-standing member becomes its owner."
            : "Leave this league? You can rejoin later with the invite code.";
          if (!window.confirm(msg)) return;
          start(async () => {
            const res = await leaveLeague(leagueId);
            if (res?.error) setError(res.error);
          });
        }}
      >
        {pending ? "Leaving…" : "Leave league"}
      </button>
      {error && <p className="text-sm text-loss" role="alert">{error}</p>}
    </div>
  );
}

export function RemoveButton({ leagueId, memberId, name }: { leagueId: number; memberId: number; name: string }) {
  const [pending, start] = useTransition();
  return (
    <button
      type="button"
      className="text-xs text-muted hover:text-loss disabled:opacity-50"
      disabled={pending}
      aria-label={`Remove ${name} from the league`}
      onClick={() => {
        if (!window.confirm(`Remove ${name} from this league?`)) return;
        start(async () => {
          const res = await removeMember(leagueId, memberId);
          if (res?.error) window.alert(res.error);
        });
      }}
    >
      Remove
    </button>
  );
}
