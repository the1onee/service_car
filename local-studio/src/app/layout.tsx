import type { Metadata } from "next";
import Link from "next/link";
import "./globals.css";

export const metadata: Metadata = {
  title: "Local Video Studio",
  description: "Personal local video generation studio with pluggable providers",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="ar" dir="rtl">
      <body>
        <div className="mx-auto min-h-screen max-w-6xl px-4 py-6">
          <header className="mb-8 flex flex-wrap items-end justify-between gap-4 border-b border-[var(--border)] pb-4">
            <div>
              <p className="text-sm text-[var(--muted)]">منصة فيديو محلية · Local-only</p>
              <h1 className="text-2xl font-semibold tracking-tight sm:text-3xl">
                Local Video Studio
              </h1>
            </div>
            <nav className="flex flex-wrap gap-2 text-sm">
              <Link className="btn btn-ghost" href="/">
                توليد / Generate
              </Link>
              <Link className="btn btn-ghost" href="/providers">
                مزودون / Providers
              </Link>
              <Link className="btn btn-ghost" href="/settings">
                ميزانية / Budget
              </Link>
            </nav>
          </header>
          {children}
        </div>
      </body>
    </html>
  );
}
