"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { SUPABASE_ANON_KEY, SUPABASE_URL, isSupabaseConfigured } from "@/lib/supabase/env";

type Account = { username: string; created_at: string };

type Line = { kind: "bot" | "me" | "err"; text: string };

type SiteProfile = {
  id: string;
  username: string;
  bio: string | null;
  avatar_url: string | null;
  rating: number | string | null;
  review_count: number | null;
  sales_count: number | null;
  banned: boolean | null;
  verified_seller: boolean | null;
  created_at: string | null;
};

type SiteListing = {
  id: string;
  title: string;
  price: number | string;
  status: string;
  created_at: string;
};

type SiteNotification = {
  id: string;
  title: string;
  body: string | null;
  created_at: string;
  read_at: string | null;
};

type SiteConversation = { id: string; other: string; last_message_at: string };

type SiteData = {
  profile: SiteProfile | null;
  listings: SiteListing[];
  notifications: SiteNotification[];
  conversations: SiteConversation[];
};

const HELP = [
  "TalkBot komutları:",
  "/olustur İSİM  — yeni hesap (en fazla 2)",
  "/sil İSİM  — oluşturulmuş hesabı siler",
  "/kontrol  — hesaba gerçek giriş yap, siteyi o hesapla aç",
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

function relTime(iso: string | null) {
  if (!iso) return "";
  const diff = Date.now() - new Date(iso).getTime();
  const min = Math.round(diff / 60000);
  if (min < 1) return "şimdi";
  if (min < 60) return `${min} dk`;
  const hour = Math.round(min / 60);
  if (hour < 24) return `${hour} sa`;
  return `${Math.round(hour / 24)} gün`;
}

/** TalkBot — yalnızca kurucu. Kontrol modu, hedef hesabın GERÇEK oturumunu açar. */
export function TalkbotPanel() {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [lines, setLines] = useState<Line[]>([
    { kind: "bot", text: "TalkBot hazır. Komut için /yardim yaz." },
  ]);
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [accounts, setAccounts] = useState<Account[]>([]);
  const scroller = useRef<HTMLDivElement | null>(null);

  const [siteOpen, setSiteOpen] = useState(false);
  const [siteBusy, setSiteBusy] = useState(false);
  const [siteName, setSiteName] = useState<string | null>(null);
  const [siteTab, setSiteTab] = useState<"profil" | "ilanlar" | "mesajlar" | "bildirimler">("profil");
  const [site, setSite] = useState<SiteData | null>(null);
  const siteClient = useRef<SupabaseClient | null>(null);

  const push = (line: Line) => setLines((prev) => [...prev, line]);

  useEffect(() => {
    if (scroller.current) scroller.current.scrollTop = scroller.current.scrollHeight;
  }, [lines]);

  async function refreshAccounts() {
    if (!supabase) return [] as Account[];
    const { data, error } = await supabase.rpc("talkbot_list");
    if (error) {
      push({
        kind: "err",
        text: /could not find the function/i.test(error.message)
          ? "Sunucuda TalkBot kurulu değil: talkbot.sql çalıştır."
          : error.message,
      });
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

  function closeSite() {
    setSiteOpen(false);
    setSite(null);
    setSiteName(null);
    const client = siteClient.current;
    siteClient.current = null;
    if (client) void client.auth.signOut();
  }

  async function openSite(name: string) {
    if (!supabase || !isSupabaseConfigured) return;
    setSiteName(name);
    setSiteOpen(true);
    setSiteBusy(true);
    setSite(null);
    setSiteTab("profil");

    try {
      const { data, error } = await supabase.rpc("talkbot_credentials", { p_name: name });
      if (error) throw new Error(error.message);
      const row = (data ?? {}) as Record<string, unknown>;
      if (row.ok === false) throw new Error(String(row.error ?? "Bilgiler alınamadı."));
      if (row.login !== true) {
        throw new Error(
          "Bu hesap giriş için hazır değil. talkbot-login.sql çalıştır, hesabı /sil ile silip yeniden /olustur.",
        );
      }

      const email = String(row.email ?? "");
      const password = String(row.password ?? "");

      // Sahibin oturumundan AYRI istemci: kendi storage anahtarı, oturum kalıcı değil.
      const client = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
        auth: {
          storageKey: `talkbot-as-${name.toLowerCase()}`,
          storage: window.sessionStorage,
          persistSession: false,
          autoRefreshToken: false,
          detectSessionInUrl: false,
        },
      });
      siteClient.current = client;

      let sign = await client.auth.signInWithPassword({ email, password });

      // İlk giriş hatası: kaydı onar (token alanları / identity) ve bir kez daha dene
      if (sign.error) {
        await supabase.rpc("talkbot_repair", { p_name: name });
        sign = await client.auth.signInWithPassword({ email, password });
      }

      if (sign.error) {
        const msg = sign.error.message;
        if (/database error querying schema|invalid login credentials|invalid_credentials/i.test(msg)) {
          throw new Error(
            "Giriş yapılamadı. Panel onarımı denedi ama olmadı: talkbot-login-v2.sql çalıştır, sonra hesabı /sil + /olustur ile yenile.",
          );
        }
        throw new Error(`Giriş yapılamadı: ${msg}`);
      }

      const asUser = sign.data.user;
      if (!asUser) throw new Error("Oturum açılamadı.");

      const [{ data: profileRow }, { data: listingRows }, { data: notifRows }, { data: convRows }] =
        await Promise.all([
          client.from("profiles").select("*").eq("id", asUser.id).maybeSingle(),
          client
            .from("listings")
            .select("id, title, price, status, created_at")
            .eq("seller_id", asUser.id)
            .order("created_at", { ascending: false })
            .limit(20),
          client
            .from("notifications")
            .select("id, title, body, created_at, read_at")
            .eq("user_id", asUser.id)
            .order("created_at", { ascending: false })
            .limit(20),
          client
            .from("conversations")
            .select("id, user_a, user_b, last_message_at")
            .order("last_message_at", { ascending: false })
            .limit(20),
        ]);

      const conversationsRaw = (convRows ?? []) as {
        id: string;
        user_a: string;
        user_b: string;
        last_message_at: string;
      }[];
      const otherIds = conversationsRaw.map((c) => (c.user_a === asUser.id ? c.user_b : c.user_a));
      let nameMap = new Map<string, string>();
      if (otherIds.length) {
        const { data: others } = await client
          .from("profiles")
          .select("id, username")
          .in("id", otherIds);
        nameMap = new Map(
          ((others ?? []) as { id: string; username: string }[]).map((p) => [p.id, p.username]),
        );
      }

      setSite({
        profile: (profileRow ?? null) as SiteProfile | null,
        listings: (listingRows ?? []) as SiteListing[],
        notifications: (notifRows ?? []) as SiteNotification[],
        conversations: conversationsRaw.map((c) => ({
          id: c.id,
          other: nameMap.get(c.user_a === asUser.id ? c.user_b : c.user_a) ?? "kullanıcı",
          last_message_at: c.last_message_at,
        })),
      });
      push({ kind: "bot", text: `@${name} olarak giriş yapıldı. Site o hesapla açık — senin oturumun duruyor.` });
    } catch (err) {
      const message = err instanceof Error ? err.message : String(err);
      push({ kind: "err", text: message });
      closeSite();
    } finally {
      setSiteBusy(false);
    }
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
      push({
        kind: "bot",
        text:
          row.login === true
            ? `@${String(row.username)} oluşturuldu. /kontrol ile o hesapla siteye gir.`
            : `@${String(row.username)} oluşturuldu ama giriş şifresi kurulamadı — talkbot-login.sql çalıştır.`,
      });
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
      if (siteName && siteName.toLowerCase() === arg.toLowerCase()) closeSite();
      return;
    }

    if (cmd === "/kontrol") {
      const list = await refreshAccounts();
      if (arg) return void openSite(arg);
      if (!list.length) return push({ kind: "bot", text: "Önce /olustur İSİM ile hesap aç." });
      push({ kind: "bot", text: "Hangi hesapla siteye gireceksin? Aşağıdan seç:" });
      return;
    }

    push({ kind: "err", text: `Bilinmeyen komut: ${cmdRaw}. /yardim yaz.` });
  }

  const siteRows = siteTab === "ilanlar" ? site?.listings ?? [] : [];
  const profile = site?.profile ?? null;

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
              Hesap aç, sil, çıkış yapmadan o hesapla siteye gir · en fazla 2 hesap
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
              onClick={() => void openSite(account.username)}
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

      {siteOpen ? (
        <div className="fixed inset-0 z-[80] overflow-y-auto bg-black/85 p-2 backdrop-blur-sm sm:p-6">
          <div className="mx-auto flex min-h-full w-full max-w-4xl flex-col overflow-hidden rounded-3xl border border-white/15 bg-[#0b0b12]">
            <div className="flex flex-wrap items-center justify-between gap-2 border-b border-white/10 bg-white/5 px-4 py-3">
              <div className="flex items-center gap-3">
                <span className="grid h-8 w-8 place-items-center rounded-xl bg-orange-500 text-sm font-black text-black">
                  C
                </span>
                <div>
                  <p className="text-sm font-black text-white">CPMSatis</p>
                  <p className="text-[11px] text-white/50">
                    kontrol modu · @{siteName ?? "—"} olarak giriş yapıldı
                  </p>
                </div>
              </div>
              <button
                type="button"
                onClick={closeSite}
                className="rounded-full bg-white/10 px-3 py-1.5 text-xs font-black text-white"
              >
                ✕ Kapat
              </button>
            </div>

            {siteBusy ? (
              <div className="flex flex-1 items-center justify-center gap-2 p-16 text-sm text-white/60">
                <Spinner /> o hesapla giriş yapılıyor…
              </div>
            ) : site ? (
              <div className="flex-1">
                <div className="flex gap-1 overflow-x-auto border-b border-white/10 px-3 py-2">
                  {([
                    ["profil", "Profil"],
                    ["ilanlar", `İlanlar (${site.listings.length})`],
                    ["mesajlar", `Mesajlar (${site.conversations.length})`],
                    ["bildirimler", `Bildirimler (${site.notifications.length})`],
                  ] as const).map(([key, label]) => (
                    <button
                      key={key}
                      type="button"
                      onClick={() => setSiteTab(key)}
                      className={
                        siteTab === key
                          ? "rounded-full bg-orange-500 px-3 py-1.5 text-xs font-black text-black"
                          : "rounded-full bg-white/5 px-3 py-1.5 text-xs font-bold text-white/60 hover:bg-white/10"
                      }
                    >
                      {label}
                    </button>
                  ))}
                </div>

                <div className="space-y-4 p-4">
                  {siteTab === "profil" ? (
                    <>
                      <div className="flex items-center gap-4 rounded-2xl border border-white/10 bg-white/5 p-4">
                        <div className="grid h-16 w-16 shrink-0 place-items-center rounded-full bg-gradient-to-br from-sky-500 to-indigo-600 text-2xl font-black text-white">
                          {(profile?.username ?? "?").slice(0, 1).toUpperCase()}
                        </div>
                        <div className="min-w-0">
                          <p className="truncate text-lg font-black text-white">@{profile?.username}</p>
                          <p className="line-clamp-2 text-xs text-white/50">
                            {profile?.bio || "Biyografi yok."}
                          </p>
                          <div className="mt-2 flex flex-wrap gap-1.5 text-[10px] font-black">
                            {profile?.verified_seller ? (
                              <span className="rounded-full bg-amber-400/20 px-2 py-0.5 text-amber-200">
                                Onaylı Satıcı
                              </span>
                            ) : null}
                            {profile?.banned ? (
                              <span className="rounded-full bg-red-500/20 px-2 py-0.5 text-red-200">
                                BANLI
                              </span>
                            ) : null}
                            <span className="rounded-full bg-white/10 px-2 py-0.5 text-white/60">
                              {profile?.created_at ? `kayıt ${relTime(profile.created_at)}` : "yeni"}
                            </span>
                          </div>
                        </div>
                      </div>
                      <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
                        {[
                          { label: "Puan", value: num(profile?.rating).toFixed(2) },
                          { label: "Satış", value: num(profile?.sales_count) },
                          { label: "Değerlendirme", value: num(profile?.review_count) },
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
                      <p className="text-center text-[11px] text-white/35">
                        Bu pencere o hesabın kendi oturumuyla çalışır; ana hesabından çıkış yapmadın.
                      </p>
                    </>
                  ) : null}

                  {siteTab === "ilanlar" ? (
                    <div className="rounded-2xl border border-white/10 bg-black/30">
                      {siteRows.length ? (
                        <ul className="divide-y divide-white/5">
                          {site.listings.map((listing) => (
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
                        <p className="px-3 py-6 text-center text-xs text-white/40">İlan yok.</p>
                      )}
                    </div>
                  ) : null}

                  {siteTab === "mesajlar" ? (
                    <div className="rounded-2xl border border-white/10 bg-black/30">
                      {site.conversations.length ? (
                        <ul className="divide-y divide-white/5">
                          {site.conversations.map((conv) => (
                            <li key={conv.id} className="flex items-center justify-between gap-3 px-3 py-2 text-sm">
                              <span className="truncate font-semibold text-white/90">@{conv.other}</span>
                              <span className="text-[11px] text-white/40">{relTime(conv.last_message_at)}</span>
                            </li>
                          ))}
                        </ul>
                      ) : (
                        <p className="px-3 py-6 text-center text-xs text-white/40">Sohbet yok.</p>
                      )}
                    </div>
                  ) : null}

                  {siteTab === "bildirimler" ? (
                    <div className="rounded-2xl border border-white/10 bg-black/30">
                      {site.notifications.length ? (
                        <ul className="divide-y divide-white/5">
                          {site.notifications.map((item) => (
                            <li key={item.id} className="px-3 py-2">
                              <p className="text-sm font-semibold text-white/90">{item.title}</p>
                              {item.body ? (
                                <p className="line-clamp-2 text-xs text-white/50">{item.body}</p>
                              ) : null}
                              <p className="text-[10px] text-white/35">{relTime(item.created_at)}</p>
                            </li>
                          ))}
                        </ul>
                      ) : (
                        <p className="px-3 py-6 text-center text-xs text-white/40">Bildirim yok.</p>
                      )}
                    </div>
                  ) : null}
                </div>

                {/* site alt menüsü */}
                <div className="sticky bottom-0 flex items-center justify-around border-t border-white/10 bg-[#0b0b12]/95 px-2 py-2 backdrop-blur">
                  {([
                    ["profil", "Profil", "👤"],
                    ["ilanlar", "İlanlar", "🗂"],
                    ["mesajlar", "Mesajlar", "💬"],
                    ["bildirimler", "Bildirimler", "🔔"],
                  ] as const).map(([key, label, icon]) => (
                    <button
                      key={key}
                      type="button"
                      onClick={() => setSiteTab(key)}
                      className={
                        siteTab === key
                          ? "flex flex-col items-center gap-0.5 text-[10px] font-black text-orange-400"
                          : "flex flex-col items-center gap-0.5 text-[10px] font-bold text-white/45"
                      }
                    >
                      <span className="text-base">{icon}</span>
                      {label}
                    </button>
                  ))}
                </div>
              </div>
            ) : (
              <div className="p-10 text-center text-sm text-white/50">Görünüm açılamadı.</div>
            )}
          </div>
        </div>
      ) : null}
    </div>
  );
}
