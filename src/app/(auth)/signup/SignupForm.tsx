"use client";

import Link from "next/link";
import { useActionState } from "react";
import { signUp } from "../actions";

export function SignupForm() {
  const [state, action, pending] = useActionState(signUp, undefined);
  return (
    <form action={action} className="space-y-4">
      <div>
        <label className="label" htmlFor="display_name">Display name (shown on the leaderboard)</label>
        <input className="input" id="display_name" name="display_name" required minLength={2} maxLength={30} />
      </div>
      <div>
        <label className="label" htmlFor="email">Email</label>
        <input className="input" id="email" name="email" type="email" required autoComplete="email" />
      </div>
      <div>
        <label className="label" htmlFor="password">Password (8+ characters)</label>
        <input className="input" id="password" name="password" type="password" required minLength={8} autoComplete="new-password" />
      </div>
      <div className="rounded-lg border border-accent/40 bg-accent/5 p-3 text-sm space-y-2">
        <label className="flex gap-2 items-start">
          <input type="checkbox" name="adult" required className="mt-1" />
          <span>I confirm I am 18 years of age or older.</span>
        </label>
        <label className="flex gap-2 items-start">
          <input type="checkbox" name="notice" required className="mt-1" />
          <span>
            I understand every rupee in this game is <strong>game money, not real</strong>. It
            cannot be bought, deposited, won or withdrawn, and the game gives no investment advice.
          </span>
        </label>
      </div>
      {state?.error && <p className="text-sm text-loss" role="alert">{state.error}</p>}
      <button className="btn btn-primary w-full" disabled={pending}>
        {pending ? "Creating account…" : "Create account"}
      </button>
      <p className="text-sm text-muted text-center">
        Already playing? <Link href="/login" className="text-accent">Log in</Link>
      </p>
    </form>
  );
}
