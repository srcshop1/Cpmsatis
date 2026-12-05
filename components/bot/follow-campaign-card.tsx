"use client";

import { useMemo, useState } from "react";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

type CampaignMeta = {
  campaign?: string;
  title?: string;
  body?: string;
  reward?: string;
  winners_limit?: number | null;
  winners?: number;
  targets?: string[];
  leave_allowed?: boolean;
};

/** Lumi Bot "Takip Et · Kazan" mesaj kartı */
export function FollowCampaignCard({ meta }: { meta: unknown }) {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const data = (meta ?? {}) as CampaignMeta;
  const campaign = data.campaign ?? "";
  const targets = Array.isArray(data.targets) ? data.targets : [];

  const [busy, setBusy] = useState<"follow" | "claim" | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState(false);

  async function followAll() {
    if (!supabase || !campaign) return;
    setBusy("follow");
    setError(null);
    setNotice(null);
    const { data: res, error: rpcError } = await supabase.rpc("campaign_follow_all", { p_campaign: campaign });
    setBusy(null);
    if (rpcError) return setError("Takip edilemedi. Tekrar dene.");
    const row = (res ?? {}) as Record<string, unknown>;
    setNotice(`${String(row.followed ?? 0)} hesap takip edildi. Şimdi “Kazan”a basabilirsin.`);
  }

  async function claim() {
    if (!supabase || !campaign) return;
    setBusy("claim");
    setError(null);
    setNotice(null);
    const { data: res, error: rpcError } = await supabase.rpc("campaign_claim", { p_campaign: campaign });
    setBusy(null);
    if (rpcError) return setError("Ödül alınamadı. Tekrar dene.");
    const row = (res ?? {}) as Record<string, unknown>;
    if (row.ok === false) return setError(String(row.error ?? "Ödül alınamadı."));
    setDone(true);
    setNotice(`Ödülünü aldın: ${String(row.reward ?? data.reward ?? "")}`);
  }

  return (
    <div className="w-full rounded-2xl border border-orange-400/30 bg-[#141007] p-3">
      <div className="flex items-center gap-2">
        <span className="rounded-full bg-orange-500/20 px-2 py-0.5 text-[10px] font-black text-orange-200">
          TAKİP ET · KAZAN
        </span>
        {data.winners_limit ? (
          <span className="rounded-full bg-white/10 px-2 py-0.5 text-[10px] font-bold text-white/60">
            {String(data.winners ?? 0)}/{String(data.winners_limit)} kazandı
          </span>
        ) : (
          <span className="rounded-full bg-white/10 px-2 py-0.5 text-[10px] font-bold text-white/60">
            limit yok
          </span>
        )}
      </div>

      <p className="mt-2 text-sm font-black text-white">{data.title ?? "Kampanya"}</p>
      {data.body ? <p className="mt-1 whitespace-pre-wrap text-xs text-white/70">{data.body}</p> : null}

      <div className="mt-2 rounded-xl bg-black/40 p-2">
        <p className="text-[10px] font-bold uppercase tracking-wide text-white/40">Ödül</p>
        <p className="text-sm font-black text-emerald-300">{data.reward ?? "—"}</p>
      </div>

      {targets.length ? (
        <div className="mt-2">
          <p className="text-[10px] font-bold uppercase tracking-wide text-white/40">
            Takip edilmesi gerekenler ({targets.length})
          </p>
          <div className="mt-1 flex flex-wrap gap-1">
            {targets.slice(0, 20).map((name) => (
              <span
                key={name}
                className="rounded-full bg-white/10 px-2 py-0.5 text-[10px] font-bold text-white/70"
              >
                @{name}
              </span>
            ))}
            {targets.length > 20 ? (
              <span className="rounded-full bg-white/10 px-2 py-0.5 text-[10px] font-bold text-white/50">
                +{targets.length - 20}
              </span>
            ) : null}
          </div>
        </div>
      ) : null}

      {data.leave_allowed === false ? (
        <p className="mt-2 text-[10px] font-bold text-amber-300">
          Not: Ödülü aldıktan sonra takibi bırakamazsın.
        </p>
      ) : null}

      <div className="mt-3 flex gap-2">
        <button
          type="button"
          onClick={() => void followAll()}
          disabled={busy !== null || !targets.length}
          className="h-9 flex-1 rounded-xl bg-white/10 text-xs font-black text-white disabled:opacity-40"
        >
          {busy === "follow" ? <Spinner /> : "Hepsini Takip Et"}
        </button>
        <button
          type="button"
          onClick={() => void claim()}
          disabled={busy !== null || done}
          className="h-9 flex-1 rounded-xl bg-orange-500 text-xs font-black text-black disabled:opacity-40"
        >
          {busy === "claim" ? <Spinner /> : done ? "Alındı ✓" : "Kazan"}
        </button>
      </div>

      {notice ? <p className="mt-2 text-[11px] font-bold text-emerald-300">{notice}</p> : null}
      {error ? <p className="mt-2 text-[11px] font-bold text-red-300">{error}</p> : null}
    </div>
  );
}
