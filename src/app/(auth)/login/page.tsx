import { AuthShell } from "../AuthShell";
import { LoginForm } from "./LoginForm";

export default async function LoginPage({ searchParams }: PageProps<"/login">) {
  const { error, next } = await searchParams;
  return (
    <AuthShell title="Log in" subtitle="Pick up where you left off.">
      {error === "verify" && (
        <p className="mb-4 text-sm text-loss">
          That verification link is invalid or expired. Log in to get a new one, or sign up again.
        </p>
      )}
      <LoginForm next={typeof next === "string" ? next : undefined} />
    </AuthShell>
  );
}
