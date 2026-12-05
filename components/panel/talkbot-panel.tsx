"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

type Account = { username: string; created_at: string };

type ViewProfile = {
  id?: string;
  username?: string;
  bio?: string | null;
  avatar_url?: string | null;
  rating?: number | string | null;
  review_count?: number | null;
  sales_count?: number | null;
  banned?: boolean | null;
  verified_seller?: boolean | null;
  equipped_frame?: string | null;
  created_at?: string | null;
};

type ViewListing = {
  id: string;
  title: string;
  price: number | string;
  status: string;
  created_at: string;
};

type ViewData = {
  profile: ViewProfile | null;
  listings: ViewListing[];
  reviews: number;
  roles: string[];
  messages: number;
};

type Line = { kind: "bot" | "me" | "err"; text: string };

const HELP = [
  "TalkBot komutları:",
  "/olustur İSİM  — yeni hesap (en fazla 2)",
  "/sil İSİM  — oluşturulmuş hesabı siler",
  "/kontrol  — hesabı seç, CPMSatis görünümünü aç",
  "/liste  — oluşturulmuş hesaplar",
];

function num(value: unknown) {
  const n = Number(value ?? 0);
  return Number.isFinite(n) ? n : 0;
}

function money(value: number | string) {
  const n = Number(value ?? 0);
  if (!Number.isFinite(n)) return "—";
  return n.toLocaleString("tr-TR", { maximumFractionDigits: 0 }) + " ₺";
}

/** TalkBot — yalnızca kurucu. Sohbete komut yazarak hesap oluşturur ve kontrol eder. */
export function TalkbotPanel() {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [lines, setLines] = useState<Line[]>([
    { kind: "bot", text: "TalkBot hazır. Komut için /yardim yaz." },
  ]);
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const [view, setView] = useState<ViewData | null>(null);
  const [viewName, setViewName] = useState<string | null>(null);
  const [viewBusy, setViewBusy] = useState(false);
  const scroller = useRef<HTMLDivElement | null>(null);

  const push = (line: Line) => setLines((prev) => [...prev, line]);

  useEffect(() => {
    if (scroller.current) scroller.current.scrollTop = scroller.current.scrollHeight;
  }, [lines]);

  async function refreshAccounts() {
    if (!supabase) return [] as Account[];
    const { data, error } = await supabase.rpc("talkbot_list");
    if (error) {
      if (/could not find the function/i.test(error.message)) {
        push({ kind: "err", text: "Sunucuda TalkBot kurulu değil: talkbot.sql çalıştır." });
      } else {
        push({ kind: "err", text: error.message });
      }
      return [] as Account[];
    }
    const row = (data ?? {}) as Record<string, unknown>;
    if (row.ok === false) {
      push({ kind: "err", text: String(row.error ?? "Liste alınamadı.") });
      return [] as Account[];
    }
    const list = Array.isArray(row.accounts) ? (row.accounts as Account[]) : [];
    setAccounts(list);
    return list;
  }

  useEffect(() => {
    void refreshAccounts();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [supabase]);

  async function openView(name: string) {
    if (!supabase) return;
    setViewBusy(true);
    setViewName(name);
    setView({ profile: { username: name }, listings: [], reviews: 0, roles: [], messages: 0 });
    const { data, error } = await supabase.rpc("talkbot_view", { p_name: name });
    setViewBusy(false);
    if (error) {
      push({ kind: "err", text: error.message });
      setView(null);
      setViewName(null);
      return;
    }
    const row = (data ?? {}) as Record<string, unknown>;
    if (row.ok === false) {
      push({ kind: "err", text: String(row.error ?? "Görünüm açılamadı.") });
      setView(null);
      setViewName(null);
      return;
    }
    setView({
      profile: (row.profile ?? null) as ViewProfile | null,
      listings: Array.isArray(row.listings) ? (row.listings as ViewListing[]) : [],
      reviews: num(row.reviews),
      roles: Array.isArray(row.roles) ? (row.roles as string[]) : [],
      messages: num(row.messages),
    });
    push({ kind: "bot", text: `@${name} görünümü açıldı. Kapatmak için ✕.` });
  }

  async function run(raw: string) {
    const text = raw.trim();
    if (!text) return;
    push({ kind: "me", text });
    setInput("");
    if (!supabase) return;

    const [cmdRaw, ...rest] = text.split(/\s+/);
    const cmd = cmdRaw.toLowerCase();
    const arg = rest.join(" ").trim();

    if (cmd === "/yardim" || cmd === "/help") {
      for (const row of HELP) push({ kind: "bot", text: row });
      return;
    }

    if (cmd === "/liste") {
      const list = await refreshAccounts();
      push({
        kind: "bot",
        text: list.length
          ? list.map((a) => `• @${a.username}`).join("\n")
          : "Henüz hesap yok. /olustur İSİM",
      });
      return;
    }

    if (cmd === "/olustur") {
      if (!arg) return push({ kind: "err", text: "Kullanım: /olustur İSİM" });
      setBusy(true);
      const { data, error } = await supabase.rpc("talkbot_create", { p_name: arg });
      setBusy(false);
      if (error) {
        if (/could not find the function/i.test(error.message)) {
          return push({ kind: "err", text: "TalkBot kurulu değil: talkbot.sql çalıştır." });
        }
        return push({ kind: "err", text: error.message });
      }
      const row = (data ?? {}) as Record<string, unknown>;
      if (row.ok === false) return push({ kind: "err", text: String(row.error ?? "Oluşturulamadı.") });
      push({ kind: "bot", text: `@${String(row.username)} oluşturuldu. /kontrol ile açabilirsin.` });
      await refreshAccounts();
      return;
    }

    if (cmd === "/sil") {
      if (!arg) return push({ kind: "err", text: "Kullanım: /sil İSİM" });
      setBusy(true);
      const { data, error } = await supabase.rpc("talkbot_delete", { p_name: arg });
      setBusy(false);
      if (error) return push({ kind: "err", text: error.message });
      const row = (data ?? {}) as Record<string, unknown>;
      if (row.ok === false) return push({ kind: "err", text: String(row.error ?? "Silinemedi.") });
      push({ kind: "bot", text: `@${String(row.username)} silindi.` });
      await refreshAccounts();
      if (viewName && viewName.toLowerCase() === arg.toLowerCase()) {
        setView(null);
        setViewName(null);
      }
      return;
    }

    if (cmd === "/kontrol") {
      const list = await refreshAccounts();
      if (arg) return void openView(arg);
      if (!list.length) return push({ kind: "bot", text: "Önce /olustur İSİM ile hesap aç." });
      push({ kind: "bot", text: "Hangi hesabı kontrol edeceksin? Aşağıdan seç:" });
      return;
    }

    push({ kind: "err", text: `Bilinmeyen komut: ${cmdRaw}. /yardim yaz.` });
  }

  const profile = view?.profile ?? null;
  const roles = view?.roles ?? [];
  const badges = [
    ...(roles.includes("owner") ? ["Kurucu"] : []),
    ...(roles.includes("moderator") ? ["Moderatör"] : []),
    ...(profile?.verified_seller ? ["Onaylı Satıcı"] : []),
  ];

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-white/10 bg-white/5 p-4">
        <div className="flex items-center gap-3">
          <span className="grid h-10 w-10 place-items-center rounded-full bg-gradient-to-br from-fuchsia-500 to-violet-600 text-lg font-black text-white">
            T
          </span>
          <div>
            <div className="flex items-center gap-2">
              <p className="text-sm font-black text-white">TalkBot</p>
              <span className="rounded-full bg-fuchsia-500/20 px-2 py-0.5 text-[10px] font-black tracking-wide text-fuchsia-200">
                BOT
              </span>
              <span className="rounded-full bg-white/10 px-2 py-0.5 text-[10px] font-bold text-white/70">
                OWNER
              </span>
            </div>
            <p className="text-[11px] text-white/50">
              Hesap aç, sil, çıkış yapmadan kontrol et · en fazla 2 hesap
            </p>
          </div>
        </div>
        <div className="flex items-center gap-2">
          <button
            type="button"
            onClick={() => void refreshAccounts()}
            className="rounded-full border border-white/15 px-3 py-1.5 text-xs font-bold text-white/80 hover:bg-white/10"
          >
            Yenile
          </button>
          <span className="rounded-full bg-white/10 px-3 py-1.5 text-xs font-bold text-white/70">
            {accounts.length}/2 hesap
          </span>
        </div>
      </div>

      <div
        ref={scroller}
        className="h-64 overflow-y-auto rounded-2xl border border-white/10 bg-black/30 p-3 text-sm"
      >
        <div className="space-y-2">
          {lines.map((line, index) => (
            <div
              key={`${index}-${line.kind}`}
              className={
                line.kind === "me"
                  ? "ml-auto w-fit max-w-[85%] whitespace-pre-wrap rounded-2xl bg-orange-500 px-3 py-2 font-semibold text-black"
                  : line.kind === "err"
                    ? "w-fit max-w-[90%] whitespace-pre-wrap rounded-2xl border border-red-500/40 bg-red-500/10 px-3 py-2 text-red-200"
                    : "w-fit max-w-[90%] whitespace-pre-wrap rounded-2xl bg-white/10 px-3 py-2 text-white/90"
              }
            >
              {line.text}
            </div>
          ))}
          {busy ? (
            <div className="flex items-center gap-2 text-xs text-white/50">
              <Spinner /> çalışıyor…
            </div>
          ) : null}
        </div>
      </div>

      {accounts.length ? (
        <div className="flex flex-wrap gap-2">
          {accounts.map((account) => (
            <button
              key={account.username}
              type="button"
              onClick={() => void openView(account.username)}
              className="rounded-full border border-fuchsia-400/40 bg-fuchsia-500/10 px-3 py-1.5 text-xs font-bold text-fuchsia-100 hover:bg-fuchsia-500/20"
            >
              /kontrol @{account.username}
            </button>
          ))}
        </div>
      ) : null}

      <form
        onSubmit={(event) => {
          event.preventDefault();
          void run(input);
        }}
        className="flex items-center gap-2"
      >
        <input
          value={input}
          onChange={(event) => setInput(event.target.value)}
          placeholder="/olustur Test1   ·   /sil Test1   ·   /kontrol"
          className="flex-1 rounded-xl border border-white/10 bg-black/40 px-3 py-2.5 text-sm text-white placeholder:text-white/30 focus:border-fuchsia-400/60 focus:outline-none"
        />
        <button
          type="submit"
          disabled={busy}
          className="rounded-xl bg-fuchsia-500 px-4 py-2.5 text-sm font-black text-white disabled:opacity-50"
        >
          Gönder
        </button>
      </form>

      {view ? (
        <div className="fixed inset-0 z-[80] flex items-start justify-center overflow-y-auto bg-black/80 p-3 backdrop-blur-sm sm:p-6">
          <div className="w-full max-w-3xl overflow-hidden rounded-3xl border border-white/15 bg-[#0b0b12]">
            <div className="flex items-center justify-between border-b border-white/10 px-4 py-3">
              <div className="flex items-center gap-2 text-xs font-bold text-white/70">
                <span className="rounded-full bg-fuchsia-500/20 px-2 py-0.5 text-[10px] font-black text-fuchsia-200">
                  BOT
                </span>
                TalkBot · kontrol modu
              </div>
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={() => viewName && void openView(viewName)}
                  className="rounded-full border border-white/15 px-3 py-1.5 text-xs font-bold text-white/80 hover:bg-white/10"
                >
                  Yenile
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setView(null);
                    setViewName(null);
                  }}
                  className="rounded-full bg-white/10 px-3 py-1.5 text-xs font-black text-white"
                >
                  ✕
                </button>
              </div>
            </div>

            {viewBusy ? (
              <div className="flex items-center justify-center gap-2 p-10 text-sm text-white/60">
                <Spinner /> yükleniyor…
              </div>
            ) : (
              <div className="space-y-4 p-4">
                <div className="flex items-center gap-4 rounded-2xl border border-white/10 bg-white/5 p-4">
                  <div className="grid h-16 w-16 shrink-0 place-items-center rounded-full bg-gradient-to-br from-sky-500 to-indigo-600 text-2xl font-black text-white">
                    {(profile?.username ?? "?").slice(0, 1).toUpperCase()}
                  </div>
                  <div className="min-w-0">
                    <p className="truncate text-lg font-black text-white">
                      @{profile?.username ?? viewName ?? "—"}
                    </p>
                    <p className="line-clamp-2 text-xs text-white/50">
                      {profile?.bio || "Biyografi yok."}
                    </p>
                    <div className="mt-2 flex flex-wrap gap-1.5">
                      {badges.length ? (
                        badges.map((badge) => (
                          <span
                            key={badge}
                            className="rounded-full bg-amber-400/20 px-2 py-0.5 text-[10px] font-black text-amber-200"
                          >
                            {badge}
                          </span>
                        ))
                      ) : (
                        <span className="rounded-full bg-white/10 px-2 py-0.5 text-[10px] font-bold text-white/50">
                          rozet yok
                        </span>
                      )}
                      {profile?.banned ? (
                        <span className="rounded-full bg-red-500/20 px-2 py-0.5 text-[10px] font-black text-red-200">
                          BANLI
                        </span>
                      ) : null}
                    </div>
                  </div>
                </div>

                <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
                  {[
                    { label: "Puan", value: num(profile?.rating).toFixed(2) },
                    { label: "Satış", value: num(profile?.sales_count) },
                    { label: "İlan", value: view.listings.length },
                    { label: "Değerlendirme", value: view.reviews },
                  ].map((item) => (
                    <div
                      key={item.label}
                      className="rounded-xl border border-white/10 bg-black/40 p-3 text-center"
                    >
                      <p className="text-[10px] font-bold uppercase tracking-wide text-white/40">
                        {item.label}
                      </p>
                      <p className="text-lg font-black text-white">{item.value}</p>
                    </div>
                  ))}
                </div>

                <div className="rounded-2xl border border-white/10 bg-black/30">
                  <p className="border-b border-white/10 px-3 py-2 text-xs font-black text-white/70">
                    Son ilanlar
                  </p>
                  {view.listings.length ? (
                    <ul className="divide-y divide-white/5">
                      {view.listings.map((listing) => (
                        <li
                          key={listing.id}
                          className="flex items-center justify-between gap-3 px-3 py-2 text-sm"
                        >
                          <span className="min-w-0 flex-1 truncate font-semibold text-white/90">
                            {listing.title}
                          </span>
                          <span className="text-xs font-bold text-emerald-300">
                            {money(listing.price)}
                          </span>
                          <span className="rounded-full bg-white/10 px-2 py-0.5 text-[10px] font-bold text-white/60">
                            {listing.status}
                          </span>
                        </li>
                      ))}
                    </ul>
                  ) : (
                    <p className="px-3 py-4 text-center text-xs text-white/40">İlan yok.</p>
                  )}
                </div>

                <p className="text-center text-[11px] text-white/35">
                  Bu görünüm gerçek CPMSatis verisidir; oturumunu değiştirmez.
                </p>
              </div>
            )}
          </div>
        </div>
      ) : null}
    </div>
  );
}
