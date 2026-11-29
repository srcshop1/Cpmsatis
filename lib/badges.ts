export type BadgeDef = { key: string; label: string; hint?: string };

/** Panelden verilebilen hazır rozetler (üstten alta doğru öncelik sırası) */
export const BADGES: BadgeDef[] = [
  { key: "vip", label: "VIP" },
  { key: "premium", label: "Premium" },
  { key: "verified_seller", label: "Onaylı Satıcı" },
  { key: "trusted", label: "Güvenilir" },
  { key: "fast", label: "Hızlı Teslimat" },
  { key: "support", label: "Destekçi" },
];

export function badgeLabel(key: string) {
  return BADGES.find((badge) => badge.key === key)?.label ?? key;
}

/**
 * Tek doğru sıralama (yüksek = daha üstün):
 * Kurucu > Moderatör > (Bot) > VIP > Premium > Onaylı Satıcı > Güvenilir >
 * Hızlı Teslimat > Destekçi
 */
export const TAG_ORDER: Record<string, number> = {
  owner: 80,
  moderator: 70,
  fbtb: 66,
  bot: 65,
  vip: 60,
  premium: 50,
  verified_seller: 40,
  trusted: 30,
  fast: 20,
  support: 10,
};

/** Profilde rozet olarak gösterilen anahtarlar (onaylı satıcı ayrı tik ile) */
const INLINE_KEYS = new Set(
  BADGES.map((badge) => badge.key).filter((key) => key !== "verified_seller"),
);

export function sortTags(tags: string[]) {
  return [...tags].sort(
    (a, b) => (TAG_ORDER[b.toLowerCase()] ?? 0) - (TAG_ORDER[a.toLowerCase()] ?? 0),
  );
}

/** Profildeki tam rozet listesi */
export function visibleTags(tags: string[]) {
  return sortTags(tags.filter((tag) => INLINE_KEYS.has(tag.toLowerCase())));
}

/** Profil için tek doğru sıralı liste (bilinmeyenler en sonda) */
export function orderedTags(
  staffTag: string | null | undefined,
  tags: string[],
  verifiedSeller?: boolean | null,
) {
  const set = new Set<string>();
  if (staffTag) set.add(staffTag.toLowerCase());
  if (verifiedSeller) set.add("verified_seller");
  for (const tag of tags) set.add(tag.toLowerCase());
  return Array.from(set).sort((a, b) => (TAG_ORDER[b] ?? 0) - (TAG_ORDER[a] ?? 0));
}

/**
 * Sohbet listesi / sohbet başlığı için kısa rozet listesi:
 * yalnızca en üst sıradaki rozet + (o değilse) Onaylı Satıcı.
 */
export function compactTags(staffTag: string | null | undefined, tags: string[]): string[] {
  const all = [
    ...(staffTag ? [staffTag.toLowerCase()] : []),
    ...tags.map((tag) => tag.toLowerCase()),
  ].filter((tag) => (TAG_ORDER[tag] ?? 0) > 0);

  const unique = Array.from(new Set(all)).sort((a, b) => TAG_ORDER[b] - TAG_ORDER[a]);
  if (unique.length === 0) return [];

  const first = unique[0];
  const result = [first];
  if (first !== "verified_seller" && unique.includes("verified_seller")) {
    result.push("verified_seller");
  }
  return result;
}
