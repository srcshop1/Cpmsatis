import type { Metadata, Viewport } from "next";
import { AppErrorGuard } from "@/components/app-error-guard";
import { AuthProvider } from "@/components/auth/auth-provider";
import { BanGate } from "@/components/ban-gate";
import { PwaSetup } from "@/components/pwa";
import { LanguageProvider } from "@/lib/i18n";
import { AutoTranslate } from "@/components/i18n/auto-translate";
import "./globals.css";

const SITE_URL = (
  process.env.NEXT_PUBLIC_SITE_URL || "https://srcshop1.github.io/Cpmsatis"
).replace(/\/$/, "");
const SITE_NAME = "CPM Satış";
const BASE = process.env.NEXT_PUBLIC_BASE_PATH || "";
const SITE_DESC =
  "CPM araç, çizim ve krom ilanları. İlan ver, filtrele, satıcıyla mesajlaşarak anlaş.";

export const metadata: Metadata = {
  metadataBase: new URL(SITE_URL),
  title: {
    default: `${SITE_NAME} — CPM araç, çizim ve krom ilanları`,
    template: `%s · ${SITE_NAME}`,
  },
  description: SITE_DESC,
  applicationName: SITE_NAME,
  keywords: ["CPM", "CPM satış", "CPM ilan", "çizim", "araç", "krom", "takas"],
  alternates: { canonical: "/" },
  openGraph: {
    type: "website",
    locale: "tr_TR",
    url: SITE_URL,
    siteName: SITE_NAME,
    title: `${SITE_NAME} — CPM araç, çizim ve krom ilanları`,
    description: SITE_DESC,
    images: [
      {
        url: `${SITE_URL}/og-v2.png`,
        width: 1200,
        height: 630,
        alt: "CPM Satış — CPM araç, çizim ve krom ilanları",
      },
    ],
  },
  twitter: {
    card: "summary_large_image",
    title: `${SITE_NAME} — CPM ilan pazarı`,
    description: SITE_DESC,
    images: [`${SITE_URL}/og-v2.png`],
  },
  robots: { index: true, follow: true },
  manifest: `${BASE}/manifest.webmanifest`,
  appleWebApp: { capable: true, title: "CPM Satış", statusBarStyle: "black-translucent" },
  icons: {
    icon: [
      { url: `${BASE}/icon-192.png`, sizes: "192x192", type: "image/png" },
      { url: `${BASE}/icon-512.png`, sizes: "512x512", type: "image/png" },
    ],
    shortcut: [{ url: `${BASE}/icon-192.png`, sizes: "192x192", type: "image/png" }],
    apple: [{ url: `${BASE}/apple-touch-icon.png`, sizes: "180x180", type: "image/png" }],
  },
};

export const viewport: Viewport = {
  themeColor: "#07090d",
  width: "device-width",
  initialScale: 1,
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="tr">
      <body className="min-h-screen antialiased">
        <LanguageProvider>
        <AutoTranslate />
        <PwaSetup />
        <AppErrorGuard />
        <AuthProvider>
          <BanGate>{children}</BanGate>
        </AuthProvider>
        </LanguageProvider>
      </body>
    </html>
  );
}
