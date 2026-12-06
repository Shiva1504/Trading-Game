import type { Metadata } from "next";
import { Geist, Geist_Mono } from "next/font/google";
import "./globals.css";

const geistSans = Geist({ variable: "--font-geist-sans", subsets: ["latin"] });
const geistMono = Geist_Mono({ variable: "--font-geist-mono", subsets: ["latin"] });

export const metadata: Metadata = {
  title: "INR Trading Game — practise with game money",
  description:
    "Practise trading and borrowing with ₹1,000 of game money. Nothing is real: no deposits, no prizes, no withdrawals.",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en" className={`${geistSans.variable} ${geistMono.variable} h-full antialiased`}>
      <body className="min-h-full flex flex-col">
        {children}
        <footer className="mt-auto border-t border-line px-6 py-4 text-xs text-muted">
          Everything here is game money, not real. Nothing can be deposited, bought, won or
          withdrawn. Prices are shown for practice only; this game never gives investment
          advice.
        </footer>
      </body>
    </html>
  );
}
