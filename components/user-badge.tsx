"use client";

import { FrameRing } from "@/components/frame-ring";
import { ShieldIcon } from "@/components/icons";

/** Mavi tik — onaylı satıcı */
export function VerifiedTick({ size = 14 }: { size?: number }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      aria-label="Onaylı Satıcı"
      role="img"
      className="shrink-0"
    >
      <path
        d="M12 2.5l2.4 1.9 3-.4 1.2 2.8 2.7 1.4-.7 2.9 1.4 2.7-2.1 2.1-.4 3-3 .2-2.2 2-2.3-1.9-3 .4-1.2-2.8L3.1 15l.7-2.9L2.4 9.4 4.5 7.3l.4-3 3-.2L12 2.5z"
        fill="#1d9bf0"
      />
      <path
        d="M8.2 12.2l2.5 2.5 5.2-5.4"
        stroke="#fff"
        strokeWidth="2.2"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  );
}

/** "Onaylı Satıcı" yazılı mavi tik rozeti */
export function VerifiedBadge({ small = false }: { small?: boolean }) {
  return (
    <span
      className={`inline-flex items-center gap-1 rounded-md border border-[#1d9bf0]/35 bg-[#1d9bf0]/12 font-semibold text-[#7cc7ff] ${
        small ? "px-1.5 py-[1px] text-[0.55rem]" : "px-2 py-0.5 text-[0.62rem]"
      }`}
      title="Onaylı Satıcı"
    >
      <VerifiedTick size={small ? 10 : 12} />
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
    className: "border-[#1d9bf0]/45 bg-[#1d9bf0]/14 text-[#8fd0ff]",
    glow: "",
    rank: 5,
  },
};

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
        {key === "vip" && (
          <svg width={small ? 8 : 9} height={small ? 8 : 9} viewBox="0 0 24 24" fill="currentColor" aria-hidden>
            <path d="M12 2l2.6 6.3 6.8.5-5.2 4.4 1.6 6.6L12 16.6 6.2 19.8l1.6-6.6L2.6 8.8l6.8-.5L12 2z" />
          </svg>
        )}
        {key === "premium" && (
          <svg width={small ? 8 : 9} height={small ? 8 : 9} viewBox="0 0 24 24" fill="currentColor" aria-hidden>
            <path d="M12 2l3.2 6.4 7.1 1-5.1 5 1.2 7-6.4-3.3L5.6 21.4l1.2-7-5.1-5 7.1-1L12 2z" />
          </svg>
        )}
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
