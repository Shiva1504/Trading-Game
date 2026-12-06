import { AuthShell } from "../AuthShell";
import { SignupForm } from "./SignupForm";

export default function SignupPage() {
  return (
    <AuthShell title="Create your account" subtitle="Start with ₹1,000 of game money each season.">
      <SignupForm />
    </AuthShell>
  );
}
