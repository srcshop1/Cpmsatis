"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

const FRAMES = [
  { key: "member", label: "Üye" },
  { key: "verified_seller", label: "Onaylı Satıcı" },
  { key: "vip", label: "VIP" },
  { key: "premium", label: "Premium" },
  { key: "moderator", label: "Moderatör" },
  { key: "owner", label: "Kurucu" },
];

const TAGS = [
  { key: "vip", label: "VIP" },
  { key: "premium", label: "Premium" },
  { key: "verified_seller", label: "Onaylı Satıcı" },
  { key: "trusted", label: "Güvenilir" },
  { key: "fast", label: "Hızlı Teslimat" },
  { key: "support", label: "Destekçi" },
];

const ROLES = [{ key: "moderator", label: "Moderatör" }];

const PERIODS = [
  { key: "hourly", label: "Saatlik" },
  { key: "daily", label: "Günlük" },
  { key: "weekly", label: "Haftalık" },
  { key: "monthly", label: "Aylık" },
  { key: "permanent", label: "Kalıcı" },
];

type RewardKind = "frame" | "tag" | "role" | "vip" | "premium";

function splitNames(raw: string) {
  return raw
    .split(/[\n,;]+/)
    .map((item) => item.trim().replace(/^@/, ""))
    .filter(Boolean);
}

/** Lumi Bot — Takip Et · Kazan */
export function TakipKazanPanel() {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [targets, setTargets] = useState("");
  const [kind, setKind] = useState<RewardKind>("frame");
  const [frame, setFrame] = useState("vip");
  const [tag, setTag] = useState("vip");
  const [role, setRole] = useState("moderator");
  const [period, setPeriod] = useState("weekly");
  const [amount, setAmount] = useState("1");
  const [noLimit, setNoLimit] = useState(true);
  const [winners, setWinners] = useState("10");
  const [leaveAllowed, setLeaveAllowed] = useState<"yes" | "no">("yes");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [lastCampaign, setLastCampaign] = useState<string | null>(null);
  const [campaigns, setCampaigns] = useState<
    { id: string; title: string; reward_label: string; targets: number; winners: number; winners_limit: number | null; leave_allowed: boolean; created_at: string }[]
  >([]);

  const loadCampaigns = useCallback(async () => {
    if (!supabase) return;
    const { data } = await supabase.rpc("campaign_list");
    const row = (data ?? {}) as Record<string, unknown>;
    if (Array.isArray(row.campaigns)) {
      setCampaigns(
        row.campaigns as {
          id: string;
          title: string;
          reward_label: string;
          targets: number;
          winners: number;
          winners_limit: number | null;
          leave_allowed: boolean;
          created_at: string;
        }[],
      );
    }
  }, [supabase]);

  useEffect(() => {
    void loadCampaigns();
  }, [loadCampaigns]);

  const names = splitNames(targets);

  function reward() {
    if (kind === "vip" || kind === "premium") {
      return { kind, value: kind, period, amount: Number(amount) || 1 };
    }
    if (kind === "frame") return { kind, value: frame };
    if (kind === "tag") return { kind, value: tag };
    return { kind, value: role };
  }

  async function send() {
    if (!supabase) return;
    setError(null);
    setNotice(null);

    if (!title.trim()) return setError("Başlık yaz.");
    if (!body.trim()) return setError("Mesaj yaz.");
    if (names.length < 1) return setError("En az 1 kullanıcı yaz.");
    if (names.length > 1000) return setError("En fazla 1000 kullanıcı seçilebilir.");
    if (!noLimit && (Number(winners) || 0) < 1) return setError("Kazanabilecek kişi sayısı en az 1 olmalı.");

    setBusy(true);
    const { data, error: rpcError } = await supabase.rpc("campaign_create", {
      p_title: title.trim(),
      p_body: body.trim(),
      p_targets: names,
      p_reward: reward(),
      p_winners: noLimit ? null : Number(winners) || 1,
      p_leave_allowed: leaveAllowed === "yes",
    });
    setBusy(false);

    if (rpcError) {
      if (/could not find the function/i.test(rpcError.message)) {
        return setError("Takip Et · Kazan kurulu değil: takip-kazan.sql çalıştır.");
      }
      return setError(rpcError.message);
    }

    const row = (data ?? {}) as Record<string, unknown>;
    if (row.ok === false) return setError(String(row.error ?? "Gönderilemedi."));

    setLastCampaign(String(row.id ?? ""));
    void loadCampaigns();
    setNotice(
      `Gönderildi: ${String(row.sent ?? 0)} kişiye Lumi Bot mesajı gitti · takip edilecek hesap: ${String(row.targets ?? names.length)}`,
    );
  }

  async function deleteCampaign(id: string) {
    if (!supabase) return;
    if (!window.confirm("Bu Takip Et · Kazan kampanyası silinsin mi?")) return;
    setBusy(true);
    const { error: rpcError } = await supabase.rpc("campaign_delete", { p_campaign: id });
    setBusy(false);
    if (rpcError) return setError(rpcError.message);
    setNotice("Kampanya silindi.");
    await loadCampaigns();
  }

  async function clearRequirementFor(id: string) {
    if (!supabase) return;
    setBusy(true);
    const { error: rpcError } = await supabase.rpc("campaign_clear_targets", { p_campaign: id });
    setBusy(false);
    if (rpcError) return setError(rpcError.message);
    setNotice("Takip zorunluluğu kaldırıldı.");
    await loadCampaigns();
  }

  async function clearRequirement() {
    if (!supabase || !lastCampaign) return;
    setBusy(true);
    const { error: rpcError } = await supabase.rpc("campaign_clear_targets", { p_campaign: lastCampaign });
    setBusy(false);
    if (rpcError) return setError(rpcError.message);
    setNotice("Takip zorunluluğu kaldırıldı: bu kampanyada artık takip şartı yok.");
    await loadCampaigns();
  }

  return (
    <div className="space-y-3">
      <div className="card p-4">
        <h2 className="text-sm font-bold">Takip Et · Kazan</h2>
        <p className="mt-1 text-[0.7rem] text-muted-2">
          Herkese Lumi Bot mesajı gider. Mesajda iki buton olur: <b>Hepsini Takip Et</b> ve <b>Kazan</b>.
        </p>

        <input
          className="field mt-3"
          value={title}
          onChange={(event) => setTitle(event.target.value)}
          maxLength={120}
          placeholder="Başlık (ör. Haftanın kampanyası)"
        />
        <textarea
          className="field mt-2 resize-none text-[0.8rem] leading-relaxed"
          value={body}
          onChange={(event) => setBody(event.target.value)}
          rows={4}
          maxLength={2000}
          placeholder="Mesaj"
        />

        <label className="mt-3 block text-[0.7rem] font-bold text-muted-2">
          Takip edilecek kullanıcılar ({names.length}/1000)
        </label>
        <textarea
          className="field mt-1 resize-none text-[0.8rem]"
          value={targets}
          onChange={(event) => setTargets(event.target.value)}
          rows={3}
          placeholder="kullanici1, kullanici2, kullanici3"
        />

        <div className="mt-3 grid gap-2 sm:grid-cols-2">
          <label className="block text-[0.7rem] font-bold text-muted-2">
            Ödül türü
            <select
              className="field mt-1"
              value={kind}
              onChange={(event) => setKind(event.target.value as RewardKind)}
            >
              <option value="frame">Çerçeve</option>
              <option value="tag">Rozet (Tag)</option>
              <option value="role">Rol (Rank)</option>
              <option value="vip">VIP / Premium</option>
            </select>
          </label>

          {kind === "frame" ? (
            <label className="block text-[0.7rem] font-bold text-muted-2">
              Çerçeve
              <select className="field mt-1" value={frame} onChange={(e) => setFrame(e.target.value)}>
                {FRAMES.map((item) => (
                  <option key={item.key} value={item.key}>
                    {item.label}
                  </option>
                ))}
              </select>
            </label>
          ) : null}

          {kind === "tag" ? (
            <label className="block text-[0.7rem] font-bold text-muted-2">
              Rozet
              <select className="field mt-1" value={tag} onChange={(e) => setTag(e.target.value)}>
                {TAGS.map((item) => (
                  <option key={item.key} value={item.key}>
                    {item.label}
                  </option>
                ))}
              </select>
            </label>
          ) : null}

          {kind === "role" ? (
            <label className="block text-[0.7rem] font-bold text-muted-2">
              Rol
              <select className="field mt-1" value={role} onChange={(e) => setRole(e.target.value)}>
                {ROLES.map((item) => (
                  <option key={item.key} value={item.key}>
                    {item.label}
                  </option>
                ))}
              </select>
            </label>
          ) : null}

          {kind === "vip" || kind === "premium" ? (
            <>
              <label className="block text-[0.7rem] font-bold text-muted-2">
                Premium / VIP
                <select
                  className="field mt-1"
                  value={kind}
                  onChange={(event) => setKind(event.target.value as RewardKind)}
                >
                  <option value="vip">VIP</option>
                  <option value="premium">Premium</option>
                </select>
              </label>
              <label className="block text-[0.7rem] font-bold text-muted-2">
                Birim
                <select className="field mt-1" value={period} onChange={(e) => setPeriod(e.target.value)}>
                  {PERIODS.map((item) => (
                    <option key={item.key} value={item.key}>
                      {item.label}
                    </option>
                  ))}
                </select>
              </label>
              {period !== "permanent" ? (
                <label className="block text-[0.7rem] font-bold text-muted-2">
                  Kaç birim
                  <input
                    className="field mt-1"
                    type="number"
                    min={1}
                    value={amount}
                    onChange={(event) => setAmount(event.target.value)}
                  />
                </label>
              ) : null}
            </>
          ) : null}
        </div>

        <div className="mt-3 space-y-2">
          <label className="flex items-center gap-2 text-[0.72rem] font-bold text-muted-2">
            <input
              type="checkbox"
              checked={noLimit}
              onChange={(event) => setNoLimit(event.target.checked)}
              className="h-4 w-4"
            />
            Kazanabilecek kişi sayısı: limit yok
          </label>
          {!noLimit ? (
            <input
              className="field"
              type="number"
              min={1}
              value={winners}
              onChange={(event) => setWinners(event.target.value)}
              placeholder="Kaç kişi kazanabilir"
            />
          ) : null}
        </div>

        <div className="mt-3 flex flex-wrap items-center gap-2">
          <span className="text-[0.72rem] font-bold text-muted-2">Takipten çıkılabilir mi?</span>
          <button
            type="button"
            onClick={() => setLeaveAllowed("yes")}
            className={
              leaveAllowed === "yes"
                ? "rounded-full bg-emerald-500 px-3 py-1 text-xs font-black text-black"
                : "rounded-full bg-white/10 px-3 py-1 text-xs font-bold text-white/60"
            }
          >
            Evet
          </button>
          <button
            type="button"
            onClick={() => setLeaveAllowed("no")}
            className={
              leaveAllowed === "no"
                ? "rounded-full bg-red-500 px-3 py-1 text-xs font-black text-white"
                : "rounded-full bg-white/10 px-3 py-1 text-xs font-bold text-white/60"
            }
          >
            Hayır
          </button>
          <span className="text-[0.65rem] text-muted-2">
            {leaveAllowed === "no" ? "Ödül sonrası takip zorunlu (çıkma tuşu olmaz)" : "Ödül sonrası takipten çıkabilir"}
          </span>
        </div>

        <button
          type="button"
          onClick={() => void send()}
          disabled={busy}
          className="btn btn-primary mt-3 h-10 w-full text-sm disabled:opacity-50"
        >
          {busy ? <Spinner /> : "Herkesе Gönder"}
        </button>

        {lastCampaign ? (
          <button
            type="button"
            onClick={() => void clearRequirement()}
            disabled={busy}
            className="mt-2 h-9 w-full rounded-xl border border-white/15 text-xs font-bold text-white/70 hover:bg-white/10 disabled:opacity-50"
          >
            Takip ettirilen kullanıcıların zorunluluğunu kaldır
          </button>
        ) : null}

        {notice ? <p className="mt-2 text-[0.72rem] font-bold text-emerald-300">{notice}</p> : null}
        {error ? <p className="mt-2 text-[0.72rem] font-bold text-red-300">{error}</p> : null}
      </div>

      <div className="card p-4">
        <div className="flex items-center justify-between">
          <h2 className="text-sm font-bold">Gönderilen Takip Et · Kazan</h2>
          <button
            type="button"
            onClick={() => void loadCampaigns()}
            className="rounded-full border border-white/15 px-3 py-1 text-[0.7rem] font-bold text-white/70 hover:bg-white/10"
          >
            Yenile
          </button>
        </div>

        {campaigns.length ? (
          <ul className="mt-2 divide-y divide-white/5">
            {campaigns.map((item) => (
              <li key={item.id} className="py-2">
                <div className="flex items-start justify-between gap-3">
                  <div className="min-w-0">
                    <p className="truncate text-[0.8rem] font-bold text-white">{item.title}</p>
                    <p className="text-[0.66rem] text-muted-2">
                      {item.reward_label} · takip {item.targets} · kazanan {item.winners}
                      {item.winners_limit ? `/${item.winners_limit}` : " (limit yok)"} ·{" "}
                      {item.leave_allowed ? "takipten çıkılabilir" : "takip zorunlu"}
                    </p>
                  </div>
                  <div className="flex shrink-0 flex-col gap-1">
                    <button
                      type="button"
                      onClick={() => void clearRequirementFor(item.id)}
                      disabled={busy}
                      className="rounded-lg border border-white/15 px-2 py-1 text-[0.62rem] font-bold text-white/70 hover:bg-white/10 disabled:opacity-40"
                    >
                      Zorunluluğu kaldır
                    </button>
                    <button
                      type="button"
                      onClick={() => void deleteCampaign(item.id)}
                      disabled={busy}
                      className="rounded-lg border border-red-400/40 px-2 py-1 text-[0.62rem] font-black text-red-300 hover:bg-red-500/10 disabled:opacity-40"
                    >
                      Sil
                    </button>
                  </div>
                </div>
              </li>
            ))}
          </ul>
        ) : (
          <p className="mt-3 text-center text-[0.72rem] text-muted-2">Henüz kampanya gönderilmedi.</p>
        )}
      </div>
    </div>
  );
}
