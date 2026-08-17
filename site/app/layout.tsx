import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "Thermal — see what's still running on your Mac",
  description:
    "A native macOS monitor for the iOS simulators, listening ports and dev processes left running after a day's work — what each costs, and a way to end it.",
  openGraph: {
    title: "Thermal",
    description:
      "See the iOS simulators, listening ports and dev processes still running on your Mac — and what they cost.",
    type: "website",
  },
  icons: { icon: "/icon.svg" },
};

export default function RootLayout({
  children,
}: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body className="font-sans antialiased">
        <a
          href="#main"
          className="sr-only focus:not-sr-only focus:fixed focus:left-4 focus:top-4 focus:z-50 focus:rounded-md focus:bg-ink-raised focus:px-4 focus:py-2 focus:text-sm focus:text-fg focus:outline focus:outline-ink-line"
        >
          Skip to content
        </a>
        {children}
      </body>
    </html>
  );
}
