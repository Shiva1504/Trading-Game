import Link from "next/link";
import { Logo } from "@/components/AppNav";
import { Disclaimer } from "@/components/Disclaimer";

export function AuthShell({
  title,
  subtitle,
  children,
}: {
  title: string;
  subtitle?: string;
  children: React.ReactNode;
}) {
  return (
    <>
      <main className="flex flex-1 items-start justify-center px-4 pt-8 pb-10 sm:items-center sm:pt-12">
        <div className="w-full max-w-md">
          <Link href="/" className="mb-6 inline-block" aria-label="Back to home">
            <Logo />
          </Link>
          <div className="card p-5 sm:p-6">
            <h1 className="text-xl font-semibold">{title}</h1>
            {subtitle && <p className="mt-1 mb-5 text-sm text-muted">{subtitle}</p>}
            {!subtitle && <div className="mb-4" />}
            {children}
          </div>
        </div>
      </main>
      <Disclaimer className="mx-auto w-full max-w-md" />
    </>
  );
}
