import type { MetadataRoute } from "next";

export const dynamic = "force-static";

const SITE = (process.env.NEXT_PUBLIC_SITE_URL || "https://srcshop1.github.io/Cpmsatis").replace(
  /\/$/,
  "",
);
const BASE = process.env.NEXT_PUBLIC_BASE_PATH || "";
// NEXT_PUBLIC_SITE_URL alt yolu da içerebilir; çift /Cpmsatis olmaması için ayıkla
const ORIGIN = BASE && SITE.endsWith(BASE) ? SITE.slice(0, -BASE.length) : SITE;

/** Statik sayfalar. İlan detayları veritabanından geldiği için burada listelenemez. */
export default function sitemap(): MetadataRoute.Sitemap {
  const now = new Date();
  const pages: { path: string; priority: number; freq: "daily" | "weekly" | "monthly" }[] = [
    { path: "/", priority: 1, freq: "daily" },
    { path: "/ilanlar", priority: 0.9, freq: "daily" },
    { path: "/ilan/olustur", priority: 0.7, freq: "weekly" },
    { path: "/kayit", priority: 0.6, freq: "monthly" },
    { path: "/giris", priority: 0.5, freq: "monthly" },
    { path: "/diger", priority: 0.5, freq: "monthly" },
    { path: "/diger/sss", priority: 0.5, freq: "monthly" },
    { path: "/diger/onayli-satici", priority: 0.5, freq: "weekly" },
    { path: "/diger/destek", priority: 0.4, freq: "monthly" },
    { path: "/diger/canli-destek", priority: 0.4, freq: "monthly" },
  ];

  return pages.map((page) => ({
    url: `${ORIGIN}${BASE}${page.path === "/" ? "/" : page.path + "/"}`,
    lastModified: now,
    changeFrequency: page.freq,
    priority: page.priority,
  }));
}
