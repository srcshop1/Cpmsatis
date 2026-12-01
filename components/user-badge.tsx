"use client";

import { useId } from "react";
import { FrameRing } from "@/components/frame-ring";
import { compactTags, orderedTags } from "@/lib/badges";
import { ShieldIcon } from "@/components/icons";

/** Mavi tik — onaylı satıcı (parlak mühür görünümü) */
export function VerifiedTick({ size = 14 }: { size?: number }) {
  const gradId = useId();
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      aria-label="Onaylı Satıcı"
      role="img"
      className="shrink-0 drop-shadow-[0_1px_1.5px_rgba(3,20,45,0.45)]"
    >
      <defs>
        <linearGradient id={gradId} x1="0" y1="0" x2="1" y2="1">
          <stop offset="0%" stopColor="#8bdcff" />
          <stop offset="45%" stopColor="#1d9bf0" />
          <stop offset="100%" stopColor="#0a5cbf" />
        </linearGradient>
      </defs>
      <path
        d="M12 1.8l2.55 1.95 3.2-.42 1.3 2.93 2.85 1.42-.8 3.12 1.42 2.9-2.15 2.2-.5 3.15-3.2.3-2.35 2.15-2.5-2.05-3.2.5-1.3-3-2.85-1.45.8-3.1L2.1 9.5 4.25 7.3l.5-3.15 3.2-.3L12 1.8z"
        fill={`url(#${gradId})`}
        stroke="rgba(255,255,255,0.55)"
        strokeWidth="0.9"
      />
      <path
        d="M8.1 12.2l2.55 2.6 5.3-5.5"
        stroke="#fff"
        strokeWidth="2.35"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  );
}

/** "Onaylı Satıcı" yazılı mavi mühür rozeti */
export function VerifiedBadge({ small = false }: { small?: boolean }) {
  return (
    <span
      className={`inline-flex items-center rounded-full border border-white/30 bg-gradient-to-r from-[#8bdcff] via-[#1d9bf0] to-[#0a5cbf] font-black uppercase tracking-[0.06em] text-white shadow-[0_0_16px_-4px_rgba(29,155,240,0.95)] ${
        small ? "gap-[3px] px-1.5 py-[2px] text-[0.52rem]" : "gap-1 px-2 py-[3px] text-[0.6rem]"
      }`}
      title="Onaylı Satıcı"
    >
      <span
        className={`grid shrink-0 place-items-center rounded-full bg-white/95 ${
          small ? "h-2.5 w-2.5" : "h-3 w-3"
        }`}
      >
        <VerifiedTick size={small ? 8 : 10} />
      </span>
      Onaylı Satıcı
    </span>
  );
}

/** Rozet görünümleri: kurucu > moderatör > VIP > Premium */
export const TAG_STYLES: Record<
  string,
  { label: string; className: string; glow: string; rank: number }
> = {
  owner: {
    label: "KURUCU",
    className:
      "border-[#ffcf6b]/60 bg-gradient-to-r from-[#ffd76a] via-[#ffa521] to-[#c76b00] text-[#2a1600]",
    glow: "shadow-[0_0_18px_-4px_rgba(255,176,32,0.75)]",
    rank: 80,
  },
  moderator: {
    label: "MODERATÖR",
    className:
      "border-[#7cc7ff]/55 bg-gradient-to-r from-[#7dd3fc] via-[#5b9dff] to-[#4650e8] text-[#08132b]",
    glow: "shadow-[0_0_16px_-4px_rgba(91,157,255,0.7)]",
    rank: 70,
  },
  vip: {
    label: "VIP",
    className:
      "border-[#e9b8ff]/55 bg-gradient-to-r from-[#c084fc] via-[#a855f7] to-[#e0409b] text-white",
    glow: "shadow-[0_0_16px_-4px_rgba(168,85,247,0.75)]",
    rank: 60,
  },
  premium: {
    label: "PREMIUM",
    className:
      "border-[#8ff0c8]/50 bg-gradient-to-r from-[#35d49a] via-[#12b886] to-[#0b8f6a] text-[#022a1e]",
    glow: "shadow-[0_0_16px_-4px_rgba(18,184,134,0.7)]",
    rank: 50,
  },
  fbtb: {
    label: "BOT",
    className:
      "border-[#c084fc]/60 bg-gradient-to-r from-[#1a1030] via-[#3b1178] to-[#7c3aed] text-[#f2e8ff]",
    glow: "shadow-[0_0_18px_-4px_rgba(168,85,247,0.9)]",
    rank: 66,
  },
  bot: {
    label: "BOT",
    className:
      "border-[#8b5cf6]/55 bg-gradient-to-r from-[#2b1c4a] via-[#4c1d95] to-[#7c3aed] text-[#e9d5ff]",
    glow: "shadow-[0_0_16px_-4px_rgba(124,58,237,0.8)]",
    rank: 65,
  },
  verified_seller: {
    label: "ONAYLI SATICI",
    className:
      "border-white/30 bg-gradient-to-r from-[#8bdcff] via-[#1d9bf0] to-[#0a5cbf] text-white shadow-[inset_0_1px_0_rgba(255,255,255,0.35)]",
    glow: "shadow-[0_0_16px_-4px_rgba(29,155,240,0.95)]",
    rank: 40,
  },
  trusted: {
    label: "GÜVENİLİR",
    className:
      "border-[#8ff0c8]/55 bg-gradient-to-r from-[#5eead4] via-[#10b981] to-[#047857] text-[#022a1e] shadow-[inset_0_1px_0_rgba(255,255,255,0.35)]",
    glow: "shadow-[0_0_16px_-4px_rgba(16,185,129,0.85)]",
    rank: 30,
  },
  fast: {
    label: "HIZLI TESLİMAT",
    className:
      "border-[#ffd28a]/60 bg-gradient-to-r from-[#fde68a] via-[#fbbf24] to-[#d97706] text-[#2a1600] shadow-[inset_0_1px_0_rgba(255,255,255,0.4)]",
    glow: "shadow-[0_0_16px_-4px_rgba(251,191,36,0.85)]",
    rank: 20,
  },
  support: {
    label: "DESTEKÇİ",
    className:
      "border-[#ffc2e2]/55 bg-gradient-to-r from-[#fbcfe8] via-[#f472b6] to-[#db2777] text-[#3d0322] shadow-[inset_0_1px_0_rgba(255,255,255,0.35)]",
    glow: "shadow-[0_0_16px_-4px_rgba(244,114,182,0.85)]",
    rank: 10,
  },
};

/** Rozet ikonları */
function TagIcon({ tagKey, small }: { tagKey: string; small: boolean }) {
  const size = small ? 9 : 10;
  const star = (
    <svg width={small ? 8 : 9} height={small ? 8 : 9} viewBox="0 0 24 24" fill="currentColor" aria-hidden>
      <path d="M12 2l2.6 6.3 6.8.5-5.2 4.4 1.6 6.6L12 16.6 6.2 19.8l1.6-6.6L2.6 8.8l6.8-.5L12 2z" />
    </svg>
  );

  if (tagKey === "vip") return star;
  if (tagKey === "premium") {
    return (
      <svg width={small ? 8 : 9} height={small ? 8 : 9} viewBox="0 0 24 24" fill="currentColor" aria-hidden>
        <path d="M12 2l3.2 6.4 7.1 1-5.1 5 1.2 7-6.4-3.3L5.6 21.4l1.2-7-5.1-5 7.1-1L12 2z" />
      </svg>
    );
  }
  if (tagKey === "verified_seller") {
    return (
      <span
        className={`grid shrink-0 place-items-center rounded-full bg-white/95 ${
          small ? "h-2.5 w-2.5" : "h-3 w-3"
        }`}
      >
        <VerifiedTick size={small ? 8 : 10} />
      </span>
    );
  }
  if (tagKey === "trusted") {
    return (
      <svg width={size} height={size} viewBox="0 0 24 24" fill="none" aria-hidden>
        <path
          d="M12 2.4l7.4 2.6v6.1c0 4.5-3 8.1-7.4 10.2C7.6 19.2 4.6 15.6 4.6 11.1V5L12 2.4z"
          fill="currentColor"
          opacity="0.95"
        />
        <path
          d="M8.4 11.8l2.6 2.5 4.7-5"
          stroke="#052e22"
          strokeWidth="2.1"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      </svg>
    );
  }
  if (tagKey === "fast") {
    return (
      <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor" aria-hidden>
        <path d="M13.6 2L5 13.4h4.7L8.9 22l9.1-11.8h-5L13.6 2z" />
      </svg>
    );
  }
  if (tagKey === "support") {
    return (
      <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor" aria-hidden>
        <path d="M12 21s-7.6-4.7-9.3-9A5.3 5.3 0 0112 5.6 5.3 5.3 0 0121.3 12c-1.7 4.3-9.3 9-9.3 9z" />
      </svg>
    );
  }
  return null;
}

/** VIP / Premium gibi etiket rozetleri */
export function TagBadge({ tag, small = false }: { tag: string; small?: boolean }) {
  const key = tag.toLowerCase();
  const style = TAG_STYLES[key];
  const label = style?.label ?? tag;
  const fontSize = small ? "text-[0.53rem]" : "text-[0.6rem]";
  const padding = small ? "px-1.5 py-[2px]" : "px-2 py-[3px]";

  if (style) {
    return (
      <span
        className={`inline-flex items-center gap-1 rounded-full border font-extrabold uppercase tracking-[0.08em] ${style.className} ${style.glow} ${fontSize} ${padding}`}
        title={label}
      >
        <TagIcon tagKey={key} small={small} />
        {label}
      </span>
    );
  }

  return (
    <span
      className={`inline-flex items-center rounded-md border border-line bg-white/6 font-semibold text-muted ${fontSize} ${padding}`}
    >
      {label}
    </span>
  );
}

/* Kurucu / Moderatör / Bot rozet stilleri */
const STAFF_STYLES: Record<
  string,
  {
    label: string;
    title: string;
    ring: string;
    glow: string;
    inner: string;
    icon: "crown" | "shield" | "spark";
  }
> = {
  owner: {
    label: "Kurucu",
    title: "Kurucu",
    ring: "bg-gradient-to-r from-[#fff6d5] via-[#ffc247] to-[#a35b00]",
    glow: "shadow-[0_0_18px_-3px_rgba(255,184,60,0.95)]",
    inner:
      "bg-gradient-to-r from-[#3a2100] via-[#261400] to-[#150b00] text-[#ffe6a3] shadow-[inset_0_1px_0_rgba(255,236,180,0.35)]",
    icon: "crown",
  },
  moderator: {
    label: "Moderatör",
    title: "Moderatör",
    ring: "bg-gradient-to-r from-[#d5efff] via-[#5b9dff] to-[#3b2fc4]",
    glow: "shadow-[0_0_18px_-3px_rgba(91,157,255,0.9)]",
    inner:
      "bg-gradient-to-r from-[#0a1730] via-[#111c3d] to-[#0b1030] text-[#cfe6ff] shadow-[inset_0_1px_0_rgba(200,230,255,0.3)]",
    icon: "shield",
  },
  fbtb: {
    label: "BOT",
    title: "FakeMemberTransferBot · Bot",
    ring: "bg-gradient-to-r from-[#f0d9ff] via-[#a855f7] to-[#2e1065]",
    glow: "shadow-[0_0_18px_-3px_rgba(168,85,247,0.95)]",
    inner:
      "bg-gradient-to-r from-[#1a0b2e] via-[#2a1046] to-[#12071f] text-[#f0d9ff] shadow-[inset_0_1px_0_rgba(235,215,255,0.3)]",
    icon: "spark",
  },
  bot: {
    label: "Bot",
    title: "Lumi Bot",
    ring: "bg-gradient-to-r from-[#e9d5ff] via-[#a855f7] to-[#4c1d95]",
    glow: "shadow-[0_0_18px_-3px_rgba(139,92,246,0.9)]",
    inner:
      "bg-gradient-to-r from-[#1d1036] via-[#241445] to-[#150c26] text-[#e9d5ff] shadow-[inset_0_1px_0_rgba(220,200,255,0.28)]",
    icon: "spark",
  },
};

function StaffIcon({ kind, size }: { kind: "crown" | "shield" | "spark"; size: number }) {
  if (kind === "crown") {
    return (
      <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor" aria-hidden>
        <path d="M3 8.2l4.1 3.4L12 4l4.9 7.6L21 8.2l-1.7 10.4H4.7L3 8.2zm2.3 12.1h13.4v1.7H5.3v-1.7z" />
      </svg>
    );
  }
  if (kind === "shield") {
    return (
      <svg width={size} height={size} viewBox="0 0 24 24" fill="none" aria-hidden>
        <path
          d="M12 2.6l7.2 2.5v5.9c0 4.4-2.9 7.9-7.2 10-4.3-2.1-7.2-5.6-7.2-10V5.1L12 2.6z"
          fill="currentColor"
          opacity="0.95"
        />
        <path
          d="M8.6 11.9l2.5 2.4 4.6-4.9"
          stroke="#08142c"
          strokeWidth="2"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      </svg>
    );
  }
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor" aria-hidden>
      <path d="M12 2l2.2 5.6L20 9.8l-4.5 4.2 1.2 6.1-4.7-2.8-4.7 2.8 1.2-6.1L4 9.8l5.8-2.2L12 2z" />
    </svg>
  );
}

/** Kurucu / Moderatör / Bot rozeti (herkese görünür) */
export function StaffBadge({
  tag,
  small = false,
}: {
  tag: string | null | undefined;
  small?: boolean;
}) {
  if (!tag) return null;
  const key = tag.toLowerCase();
  const cfg = STAFF_STYLES[key];
  if (!cfg) return null;

  const fontSize = small ? "text-[0.52rem]" : "text-[0.6rem]";
  const padding = small ? "px-[6px] py-[2px]" : "px-2.5 py-[3px]";
  const gap = small ? "gap-[3px]" : "gap-1";

  return (
    <span
      className={`inline-flex shrink-0 rounded-full p-[1.2px] ${cfg.ring} ${cfg.glow}`}
      title={cfg.title}
    >
      <span
        className={`inline-flex items-center rounded-full font-black uppercase tracking-[0.11em] ${cfg.inner} ${fontSize} ${padding} ${gap}`}
      >
        <StaffIcon kind={cfg.icon} size={small ? 9 : 10} />
        {cfg.label}
      </span>
    </span>
  );
}

/**
 * Profildeki tam rozet listesi: tek sıralama
 * Kurucu > Moderatör > (Bot) > VIP > Premium > Onaylı Satıcı > Güvenilir >
 * Hızlı Teslimat > Destekçi
 */
export function ProfileTagList({
  staffTag,
  verifiedSeller,
  tags,
  small = false,
}: {
  staffTag?: string | null;
  verifiedSeller?: boolean | null;
  tags: string[];
  small?: boolean;
}) {
  const keys = orderedTags(staffTag, tags, verifiedSeller);
  if (keys.length === 0) return null;

  return (
    <>
      {keys.map((key) => {
        if (STAFF_STYLES[key]) return <StaffBadge key={key} tag={key} small={small} />;
        if (key === "verified_seller") return <VerifiedBadge key={key} small={small} />;
        return <TagBadge key={key} tag={key} small={small} />;
      })}
    </>
  );
}

/**
 * Sohbet listesi / sohbet başlığı için kısa rozet:
 * en üst sıradaki rozet + (o değilse) Onaylı Satıcı.
 */
export function CompactTagList({
  staffTag,
  tags,
  small = false,
}: {
  staffTag?: string | null;
  tags: string[];
  small?: boolean;
}) {
  const keys = compactTags(staffTag, tags);
  if (keys.length === 0) return null;

  return (
    <>
      {keys.map((key) =>
        STAFF_STYLES[key] ? (
          <StaffBadge key={key} tag={key} small={small} />
        ) : (
          <TagBadge key={key} tag={key} small={small} />
        ),
      )}
    </>
  );
}

/** Avatarı holografik, hareketli çerçeveyle saran kutu */
export function FramedAvatar({
  src,
  username,
  frame,
  size = 40,
  rounded = "rounded-xl",
}: {
  src?: string | null;
  username?: string | null;
  frame?: string | null;
  size?: number;
  rounded?: string;
}) {
  return (
    <FrameRing frame={frame} size={size} rounded={rounded}>
      {src ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={src} alt="" className="h-full w-full object-cover" />
      ) : (
        (username ?? "?").charAt(0).toUpperCase()
      )}
    </FrameRing>
  );
}
