"use client";

import { useId } from "react";
import { FrameRing } from "@/components/frame-ring";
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
    rank: 40,
  },
  moderator: {
    label: "MODERATÖR",
    className:
      "border-[#7cc7ff]/55 bg-gradient-to-r from-[#7dd3fc] via-[#5b9dff] to-[#4650e8] text-[#08132b]",
    glow: "shadow-[0_0_16px_-4px_rgba(91,157,255,0.7)]",
    rank: 30,
  },
  vip: {
    label: "VIP",
    className:
      "border-[#e9b8ff]/55 bg-gradient-to-r from-[#c084fc] via-[#a855f7] to-[#e0409b] text-white",
    glow: "shadow-[0_0_16px_-4px_rgba(168,85,247,0.75)]",
    rank: 20,
  },
  premium: {
    label: "PREMIUM",
    className:
      "border-[#8ff0c8]/50 bg-gradient-to-r from-[#35d49a] via-[#12b886] to-[#0b8f6a] text-[#022a1e]",
    glow: "shadow-[0_0_16px_-4px_rgba(18,184,134,0.7)]",
    rank: 10,
  },
  bot: {
    label: "BOT",
    className:
      "border-[#8b5cf6]/55 bg-gradient-to-r from-[#2b1c4a] via-[#4c1d95] to-[#7c3aed] text-[#e9d5ff]",
    glow: "shadow-[0_0_16px_-4px_rgba(124,58,237,0.8)]",
    rank: 35,
  },
  verified_seller: {
    label: "ONAYLI SATICI",
    className:
      "border-white/30 bg-gradient-to-r from-[#8bdcff] via-[#1d9bf0] to-[#0a5cbf] text-white shadow-[inset_0_1px_0_rgba(255,255,255,0.35)]",
    glow: "shadow-[0_0_16px_-4px_rgba(29,155,240,0.95)]",
    rank: 5,
  },
  trusted: {
    label: "GÜVENİLİR",
    className:
      "border-[#8ff0c8]/55 bg-gradient-to-r from-[#5eead4] via-[#10b981] to-[#047857] text-[#022a1e] shadow-[inset_0_1px_0_rgba(255,255,255,0.35)]",
    glow: "shadow-[0_0_16px_-4px_rgba(16,185,129,0.85)]",
    rank: 4,
  },
  fast: {
    label: "HIZLI TESLİMAT",
    className:
      "border-[#ffd28a]/60 bg-gradient-to-r from-[#fde68a] via-[#fbbf24] to-[#d97706] text-[#2a1600] shadow-[inset_0_1px_0_rgba(255,255,255,0.4)]",
    glow: "shadow-[0_0_16px_-4px_rgba(251,191,36,0.85)]",
    rank: 3,
  },
  support: {
    label: "DESTEKÇİ",
    className:
      "border-[#ffc2e2]/55 bg-gradient-to-r from-[#fbcfe8] via-[#f472b6] to-[#db2777] text-[#3d0322] shadow-[inset_0_1px_0_rgba(255,255,255,0.35)]",
    glow: "shadow-[0_0_16px_-4px_rgba(244,114,182,0.85)]",
    rank: 2,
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

/** Kurucu / Moderatör rozeti (herkese görünür) */
export function StaffBadge({
  tag,
  small = false,
}: {
  tag: string | null | undefined;
  small?: boolean;
}) {
  if (!tag) return null;
  const style = TAG_STYLES[tag];
  if (!style) return null;

  const fontSize = small ? "text-[0.53rem]" : "text-[0.6rem]";
  const padding = small ? "px-1.5 py-[2px]" : "px-2 py-[3px]";

  return (
    <span
      className={`inline-flex items-center gap-1 rounded-full border font-extrabold uppercase tracking-[0.09em] ${style.className} ${style.glow} ${fontSize} ${padding}`}
      title={tag === "owner" ? "Kurucu" : "Moderatör"}
    >
      <ShieldIcon width={small ? 9 : 10} height={small ? 9 : 10} />
      {style.label}
    </span>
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
