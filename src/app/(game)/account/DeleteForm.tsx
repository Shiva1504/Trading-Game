"use client";

import { useActionState } from "react";
import { deleteAccount } from "./actions";

export function DeleteForm() {
  const [state, action, pending] = useActionState(deleteAccount, undefined);
  return (
    <form action={action} className="space-y-3">
      <label className="label" htmlFor="confirm">Type DELETE to permanently remove your account and all its data</label>
      <div className="flex gap-2">
        <input id="confirm" name="confirm" className="input max-w-xs" autoComplete="off" />
        <button className="btn border border-loss text-loss" disabled={pending}>
          {pending ? "Deleting…" : "Delete my account"}
        </button>
      </div>
      {state?.error && <p className="text-sm text-loss" role="alert">{state.error}</p>}
    </form>
  );
}
