import type { MetadataRoute } from "next";

export const dynamic = "force-static";

const SITE = (process.env.NEXT_PUBLIC_SITE_URL || "https://srcshop1.github.io/Cpmsatis").replace(
  /\/$/,
  "",
);
const BASE = process.env.NEXT_PUBLIC_BASE_PATH || "";
const ORIGIN = BASE && SITE.endsWith(BASE) ? SITE.slice(0, -BASE.length) : SITE;

export default function robots(): MetadataRoute.Robots {
  return {
    rules: [
      {
        userAgent: "*",
        allow: "/",
        disallow: [
          `${BASE}/admin/`,
          `${BASE}/panel/`,
          `${BASE}/yetkili/`,
          `${BASE}/mesajlar/`,
          `${BASE}/bildirimler/`,
          `${BASE}/profil/`,
          `${BASE}/siparisler/`,
          `${BASE}/favoriler/`,
          `${BASE}/oauth/`,
          `${BASE}/sifre-yenile/`,
          `${BASE}/sifre-sifirla/`,
          `${BASE}/hesap-sil/`,
        ],
      },
    ],
    sitemap: `${ORIGIN}${BASE}/sitemap.xml`,
  };
}
