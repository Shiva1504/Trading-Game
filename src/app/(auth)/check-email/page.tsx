import Link from "next/link";
import { AuthShell } from "../AuthShell";

export default async function CheckEmailPage({ searchParams }: PageProps<"/check-email">) {
  const { email } = await searchParams;
  return (
    <AuthShell title="Check your email">
      <p className="text-sm">
        We sent a verification link to <strong>{typeof email === "string" ? email : "your inbox"}</strong>.
        Open it to verify your email; you can start playing right after.
      </p>
      <p className="mt-4 text-sm text-muted">
        Already verified? <Link href="/login" className="text-accent">Log in</Link>
      </p>
    </AuthShell>
  );
}
