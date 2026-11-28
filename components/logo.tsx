const BASE = process.env.NEXT_PUBLIC_BASE_PATH || "";

export function Logo({ compact = false }: { compact?: boolean }) {
  return (
    <a
      href={`${BASE}/`}
      className="group flex items-center gap-2.5"
      aria-label="CPM Satış ana sayfa"
    >
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img
        src={`${BASE}/logo.png`}
        alt="CPM Satış"
        width={36}
        height={36}
        className="h-9 w-9 shrink-0 rounded-[11px] object-cover shadow-[0_8px_22px_-10px_rgba(255,138,31,0.9)] transition group-hover:brightness-110"
      />
      {!compact && (
        <span className="hidden text-[1.05rem] font-extrabold tracking-tight text-text min-[380px]:inline">
          CPM<span className="text-accent">Satış</span>
        </span>
      )}
    </a>
  );
}
