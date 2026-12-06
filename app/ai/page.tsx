"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { CheckIcon, CopyIcon, SparkIcon, XIcon } from "@/components/icons";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import {
  AI_TOKEN_KEY,
  describeCommand,
  isDestructive,
  parseCommand,
  resultToText,
  type ParsedCommand,
} from "@/lib/ai-bridge";

type ListingOption = {
  listing_id: string;
  title: string;
  price: number;
  status: string;
};

type ChatOption = {
  conversation_id: string;
  with_user: string;
  last_message: string | null;
  unread: number;
};

const NEEDS_LISTING = [
  "update_price", "update_listing", "update_listing_details", "delete_listing", "renew_listing",
  "set_listing_images", "add_listing_images", "remove_listing_image",
  "set_listing_status", "restore_listing", "duplicate_listing", "list_listing",
];
const LISTING_IMAGES_BUCKET = "listing-images";
const AUTO_KEY = "cpmsatis.ai.auto";

function friendlyError(message: string) {
  if (/Anahtar geçersiz/i.test(message)) return "Anahtar geçersiz. Diğer > Yapay Zekâ bölümünden yeni anahtar al.";
  if (/iptal edilmiş/i.test(message)) return "Bu anahtar iptal edilmiş. Yeni anahtar oluştur.";
  if (/süresi dolmuş/i.test(message)) return "Anahtarın süresi dolmuş. Yeni anahtar oluştur.";
  if (/Could not find the function|schema cache|does not exist/i.test(message)) {
    return "Yapay zekâ modülü kurulmamış. Yönetici SQL dosyalarını çalıştırmalı.";
  }
  return message.replace(/^RaiseException:?\s*/i, "");
}

export default function AiBridgePage() {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);

  const [token, setToken] = useState<string | null>(null);
  const [tokenDraft, setTokenDraft] = useState("");
  const [ready, setReady] = useState(false);

  const [commandText, setCommandText] = useState("");
  const [parsed, setParsed] = useState<ParsedCommand | null>(null);
  const [listingId, setListingId] = useState("");
  const [conversationId, setConversationId] = useState("");

  const [listings, setListings] = useState<ListingOption[]>([]);
  const [chats, setChats] = useState<ChatOption[]>([]);

  const [running, setRunning] = useState(false);
  const [autoRun, setAutoRun] = useState(true);
  const [images, setImages] = useState<string[]>([]);
  const [uploading, setUploading] = useState(false);
  const [imageNote, setImageNote] = useState<string | null>(null);
  const autoRanRef = useRef<string | null>(null);
  const [result, setResult] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);

  const runAction = useCallback(
    async (authToken: string, command: ParsedCommand) => {
      if (!supabase) return { ok: false as const, message: "Bağlantı kurulamadı" };
      const { data, error: rpcError } = await supabase.rpc("ai_action", {
        p_token: authToken,
        p_action: command.action,
        p_payload: command.payload,
      });
      if (rpcError) return { ok: false as const, message: friendlyError(rpcError.message) };
      return { ok: true as const, data };
    },
    [supabase],
  );

  const loadLists = useCallback(
    async (authToken: string) => {
      const [listingRes, chatRes] = await Promise.all([
        runAction(authToken, { action: "list_my_listings", payload: {} }),
        runAction(authToken, { action: "list_messages", payload: {} }),
      ]);
      if (listingRes.ok) {
        const rows = (listingRes.data as { listings?: ListingOption[] })?.listings ?? [];
        setListings(rows.filter((row) => row.status !== "removed"));
      }
      if (chatRes.ok) {
        const rows = (chatRes.data as { conversations?: ChatOption[] })?.conversations ?? [];
        setChats(rows);
      }
    },
    [runAction],
  );

  // Anahtarı yükle (URL'de #t=... varsa onu kullan)
  useEffect(() => {
    let saved: string | null = null;
    try {
      saved = window.localStorage.getItem(AI_TOKEN_KEY);
    } catch {
      saved = null;
    }

    const hash = window.location.hash.replace(/^#/, "");
    const tokenMatch = hash.match(/^t=(.+)$/);
    if (tokenMatch) {
      const incoming = decodeURIComponent(tokenMatch[1]);
      try {
        window.localStorage.setItem(AI_TOKEN_KEY, incoming);
      } catch {
        // yok say
      }
      setToken(incoming);
      window.history.replaceState(null, "", window.location.pathname);
    } else {
      setToken(saved);
      if (hash) setCommandText(hash);
    }

    try {
      if (window.localStorage.getItem(AUTO_KEY) === "0") setAutoRun(false);
    } catch {
      // yok say
    }
    setReady(true);
  }, []);

  // Bağlantı ile gelen komut (hash değişirse de)
  useEffect(() => {
    const onHash = () => {
      const hash = window.location.hash.replace(/^#/, "");
      if (!hash) return;
      if (hash.startsWith("t=")) return;
      setCommandText(hash);
      setResult(null);
      setError(null);
    };
    window.addEventListener("hashchange", onHash);
    return () => window.removeEventListener("hashchange", onHash);
  }, []);

  // Metin değişince önizleme
  useEffect(() => {
    if (!commandText.trim()) {
      setParsed(null);
      setListingId("");
      setConversationId("");
      return;
    }
    if (/(?:^|[?&])auto=0(?:&|$)/.test(commandText)) setAutoRun(false);
    if (/(?:^|[?&])auto=1(?:&|$)/.test(commandText)) setAutoRun(true);
    const next = parseCommand(commandText);
    if (next && Array.isArray(next.payload.images) && next.payload.images.length > 0) {
      setImages((next.payload.images as string[]).slice(0, 6));
    }
    setParsed(next);
    if (next) {
      if (typeof next.payload.listing_id === "string") setListingId(next.payload.listing_id);
      if (typeof next.payload.conversation_id === "string") {
        setConversationId(next.payload.conversation_id);
      }
    }
  }, [commandText]);

  useEffect(() => {
    if (token) void loadLists(token);
  }, [token, loadLists]);

  function saveToken() {
    const clean = tokenDraft.trim();
    if (!/^cpm_ai_[a-f0-9]{10,}$/i.test(clean)) {
      setError("Anahtar cpm_ai_ ile başlar ve uzun bir kod olur.");
      return;
    }
    try {
      window.localStorage.setItem(AI_TOKEN_KEY, clean);
    } catch {
      // yok say
    }
    setToken(clean);
    setTokenDraft("");
    setError(null);
    setResult(null);
  }

  function forgetToken() {
    try {
      window.localStorage.removeItem(AI_TOKEN_KEY);
    } catch {
      // yok say
    }
    setToken(null);
    setParsed(null);
    setResult(null);
  }

  async function run() {
    if (!token || !parsed) return;

    const payload: Record<string, unknown> = { ...parsed.payload };
    if (NEEDS_LISTING.includes(parsed.action) && !payload.listing_id) {
      if (!listingId) {
        setError("Önce bir ilan seç.");
        return;
      }
      payload.listing_id = listingId;
    }
    if (parsed.action === "reply_message" && !payload.conversation_id) {
      if (!conversationId) {
        setError("Önce bir sohbet seç.");
        return;
      }
      payload.conversation_id = conversationId;
    }
    if (parsed.action === "list_messages" && conversationId && !payload.conversation_id) {
      payload.conversation_id = conversationId;
    }

    setRunning(true);
    setError(null);
    setResult(null);
    const response = await runAction(token, { action: parsed.action, payload });
    if (!response.ok) {
      setRunning(false);
      setError(response.message);
      return;
    }

    let text = resultToText(parsed.action, response.data);
    const fromCommand = Array.isArray(payload.images) ? (payload.images as string[]) : [];
    const imageList = images.length > 0 ? images : fromCommand;

    // Fotoğraf varsa ve ilan oluşturuldu/düzenlendi ise fotoğrafları ayrı komutla ekle
    if (imageList.length > 0 && ["create_listing", "update_listing", "update_listing_details"].includes(parsed.action)) {
      const created = response.data as { listing_id?: string } | null;
      const targetId = created?.listing_id ?? (payload.listing_id as string | undefined);
      if (targetId) {
        const imageRes = await runAction(token, {
          action: "set_listing_images",
          payload: { listing_id: targetId, images: imageList },
        });
        if (imageRes.ok) {
          text += `\nFotoğraf: ${imageList.length} adet eklendi.`;
          setImages([]);
        } else {
          text += `\nFotoğraf eklenemedi: ${imageRes.message}`;
        }
      }
    }

    setRunning(false);
    setResult(text);
    if (parsed.action !== "whoami") void loadLists(token);
  }

  async function copyResult() {
    if (!result) return;
    try {
      await navigator.clipboard.writeText(result);
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    } catch {
      setError("Kopyalanamadı, metni elle seç.");
    }
  }

  useEffect(() => {
    if (!autoRun || !token || !parsed) return;
    if (parsed.action === "set_listing_images") return;
    if (NEEDS_LISTING.includes(parsed.action) && !parsed.payload.listing_id && !listingId) return;
    if (parsed.action === "reply_message" && !parsed.payload.conversation_id && !conversationId) return;
    const key = `${token.slice(-8)}:${commandText.trim()}`;
    if (autoRanRef.current === key) return;
    autoRanRef.current = key;
    void run();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [autoRun, token, parsed, commandText, listingId, conversationId]);

  function toggleAuto() {
    const next = !autoRun;
    setAutoRun(next);
    try {
      window.localStorage.setItem(AUTO_KEY, next ? "1" : "0");
    } catch {
      // yok say
    }
  }

  async function uploadImages(files: FileList | null) {
    if (!files || files.length === 0 || !supabase) return;
    setUploading(true);
    setImageNote(null);
    const picked = Array.from(files).slice(0, 6 - images.length);
    const added: string[] = [];
    for (const file of picked) {
      if (!file.type.startsWith("image/")) continue;
      if (file.size > 8 * 1024 * 1024) {
        setImageNote("Bir fotoğraf 8 MB'tan büyük, atlandı.");
        continue;
      }
      const { data: authData } = await supabase.auth.getUser();
      if (!authData?.user) {
        setImageNote("Fotoğraf yüklemek için bu tarayıcıda siteye giriş yapmalısın. Alternatif: fotoğraf bağlantısı (URL) yapıştır.");
        break;
      }
      const extension = (file.name.split(".").pop() ?? "jpg").toLowerCase().replace(/[^a-z0-9]/g, "") || "jpg";
      const path = `${authData.user.id}/ai-${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${extension}`;
      const { error: upError } = await supabase.storage
        .from(LISTING_IMAGES_BUCKET)
        .upload(path, file, { cacheControl: "3600", upsert: false });
      if (upError) {
        setImageNote(`Yüklenemedi: ${upError.message}`);
        continue;
      }
      const { data: publicUrl } = supabase.storage.from(LISTING_IMAGES_BUCKET).getPublicUrl(path);
      if (publicUrl?.publicUrl) added.push(publicUrl.publicUrl);
    }
    if (added.length > 0) setImages((prev) => [...prev, ...added].slice(0, 6));
    setUploading(false);
  }

  const listingTitle = listings.find((row) => row.listing_id === listingId)?.title;
  const chatUser = chats.find((row) => row.conversation_id === conversationId)?.with_user;
  const needsListing = parsed ? NEEDS_LISTING.includes(parsed.action) && !parsed.payload.listing_id : false;
  const needsChat = parsed
    ? ["reply_message", "list_messages"].includes(parsed.action) && !parsed.payload.conversation_id
    : false;

  if (!ready) {
    return (
      <main className="mx-auto flex min-h-screen w-full max-w-xl items-center justify-center px-4">
        <Spinner />
      </main>
    );
  }

  return (
    <main className="mx-auto min-h-screen w-full max-w-xl px-4 py-6">
      <div className="flex items-center justify-between gap-3">
        <div className="flex items-start gap-2">
          <span className="mt-0.5 grid h-9 w-9 shrink-0 place-items-center rounded-xl border border-accent/40 bg-accent/10 text-accent">
            <SparkIcon width={17} height={17} />
          </span>
          <div>
            <h1 className="text-lg font-extrabold tracking-tight">Yapay Zekâ Köprüsü</h1>
            <p className="mt-0.5 text-[0.72rem] leading-relaxed text-muted-2">
              HTTP isteği atamayan yapay zekâlar için: komutu buraya yapıştır, tek dokunuşla uygula.
            </p>
          </div>
        </div>
        <Link href="/" className="shrink-0 text-[0.72rem] font-semibold text-muted-2 hover:text-text">
          Ana sayfa
        </Link>
      </div>

      {!token ? (
        <section className="mt-5 card p-4">
          <h2 className="text-sm font-bold">1. Anahtarını bağla</h2>
          <p className="mt-1 text-[0.72rem] leading-relaxed text-muted-2">
            Profil → Yapay Zekâ Devri → Anahtar oluştur. Çıkan <code>cpm_ai_…</code> kodunu buraya bir kez
            yapıştır. Kod yalnızca bu tarayıcıda saklanır, sunucuya yazılmaz.
          </p>
          <input
            value={tokenDraft}
            onChange={(event) => setTokenDraft(event.target.value)}
            placeholder="cpm_ai_…"
            className="field mt-3"
            autoComplete="off"
            spellCheck={false}
          />
          <button type="button" onClick={saveToken} className="btn btn-primary mt-2 h-10 w-full text-sm">
            <CheckIcon width={15} height={15} /> Anahtarı kaydet
          </button>
          {error && (
            <p className="mt-2 rounded-lg border border-danger/40 bg-danger/10 px-3 py-2 text-[0.7rem] text-danger">
              {error}
            </p>
          )}
          <Link
            href="/profil"
            className="mt-3 block text-center text-[0.72rem] font-semibold text-accent hover:underline"
          >
            Profilde anahtar oluştur →
          </Link>
        </section>
      ) : (
        <>
          <section className="mt-4 card p-4">
            <div className="flex items-center justify-between gap-2">
              <h2 className="text-sm font-bold">2. Komut</h2>
              <button
                type="button"
                onClick={forgetToken}
                className="text-[0.7rem] font-semibold text-danger hover:underline"
              >
                Anahtarı kaldır
              </button>
            </div>
            <p className="mt-1 text-[0.7rem] leading-relaxed text-muted-2">
              Yapay zekânın verdiği bağlantıya dokunduysan komut aşağıda hazır. Yapıştırmak için de kutuyu
              kullanabilirsin.
            </p>

            <textarea
              value={commandText}
              onChange={(event) => setCommandText(event.target.value)}
              rows={3}
              spellCheck={false}
              placeholder={"update_price?price=300000  ·  create_listing?title=...&price=...&category=cpm2\ncpm-ai: reply_message sohbet=... mesaj=Merhaba"}
              className="field mt-2 resize-y font-mono text-[0.75rem]"
            />

            <button
              type="button"
              onClick={toggleAuto}
              aria-pressed={autoRun}
              className={`mt-2 flex w-full items-center justify-between gap-2 rounded-xl border px-3 py-2 text-left transition ${
                autoRun ? "border-accent/50 bg-accent/10" : "border-line-soft bg-white/3"
              }`}
            >
              <span className="min-w-0">
                <span className="block text-[0.75rem] font-semibold">
                  <span>Onay sormadan uygula (otomatik)</span>
                </span>
                <span className="block text-[0.66rem] text-muted-2">
                  <span>Bağlantı açılır açılmaz komut çalışır. Yalnızca kendi tarayıcında geçerli.</span>
                </span>
              </span>
              <span
                className={`relative h-6 w-11 shrink-0 rounded-full transition ${
                  autoRun ? "bg-accent" : "bg-white/10"
                }`}
              >
                <span
                  className={`absolute top-0.5 h-5 w-5 rounded-full bg-white transition ${
                    autoRun ? "left-[1.4rem]" : "left-0.5"
                  }`}
                />
              </span>
            </button>

            {parsed && (
              <div className="mt-3 rounded-xl border border-accent/40 bg-accent/8 p-3">
                <p className="text-[0.7rem] font-semibold uppercase tracking-wider text-accent">Önizleme</p>
                <p className="mt-1 text-[0.8rem] leading-relaxed text-text">
                  {describeCommand(parsed, listingTitle, chatUser)}
                </p>

                {needsListing && (
                  <div className="mt-2">
                    <label className="block text-[0.66rem] font-semibold uppercase tracking-wider text-muted-2">
                      İlan seç
                    </label>
                    <select
                      value={listingId}
                      onChange={(event) => setListingId(event.target.value)}
                      className="field mt-1"
                    >
                      <option value="">— seç —</option>
                      {listings.map((row) => (
                        <option key={row.listing_id} value={row.listing_id}>
                          {row.title} · {Number(row.price).toLocaleString("tr-TR")} CPM
                        </option>
                      ))}
                    </select>
                  </div>
                )}

                {needsChat && (
                  <div className="mt-2">
                    <label className="block text-[0.66rem] font-semibold uppercase tracking-wider text-muted-2">
                      Sohbet seç
                    </label>
                    <select
                      value={conversationId}
                      onChange={(event) => setConversationId(event.target.value)}
                      className="field mt-1"
                    >
                      <option value="">— seç —</option>
                      {chats.map((row) => (
                        <option key={row.conversation_id} value={row.conversation_id}>
                          {row.with_user} · {String(row.last_message ?? "").slice(0, 40)}
                        </option>
                      ))}
                    </select>
                  </div>
                )}

                {["create_listing", "update_listing"].includes(parsed.action) && (
                  <div className="mt-2 rounded-xl border border-line-soft bg-white/3 p-2.5">
                    <p className="text-[0.66rem] font-semibold uppercase tracking-wider text-muted-2">
                      <span>Fotoğraflar (en fazla 6)</span>
                    </p>
                    <div className="mt-1.5 flex flex-wrap items-center gap-2">
                      {images.map((url) => (
                        <span key={url} className="relative">
                          {/* eslint-disable-next-line @next/next/no-img-element */}
                          <img src={url} alt="" className="h-14 w-14 rounded-lg object-cover" />
                          <button
                            type="button"
                            onClick={() => setImages((prev) => prev.filter((item) => item !== url))}
                            className="absolute -right-1 -top-1 grid h-5 w-5 place-items-center rounded-full bg-danger text-[0.65rem] font-bold text-white"
                            aria-label="Fotoğrafı kaldır"
                          >
                            ×
                          </button>
                        </span>
                      ))}
                      {images.length < 6 && (
                        <label className="grid h-14 w-14 cursor-pointer place-items-center rounded-lg border border-dashed border-line text-lg text-muted-2 hover:text-text">
                          {uploading ? <Spinner /> : "+"}
                          <input
                            type="file"
                            accept="image/*"
                            multiple
                            className="hidden"
                            onChange={(event) => {
                              void uploadImages(event.target.files);
                              event.target.value = "";
                            }}
                          />
                        </label>
                      )}
                    </div>
                    {imageNote && (
                      <p className="mt-1.5 text-[0.66rem] leading-relaxed text-danger">{imageNote}</p>
                    )}
                    <input
                      type="url"
                      placeholder="veya fotoğraf bağlantısı yapıştır (https://…)"
                      className="field mt-1.5 text-[0.72rem]"
                      onKeyDown={(event) => {
                        if (event.key !== "Enter") return;
                        event.preventDefault();
                        const value = (event.target as HTMLInputElement).value.trim();
                        if (!/^https?:\/\//i.test(value)) return;
                        setImages((prev) => [...prev, value].slice(0, 6));
                        (event.target as HTMLInputElement).value = "";
                      }}
                    />
                  </div>
                )}

                {isDestructive(parsed.action) && (
                  <p className="mt-2 rounded-lg border border-danger/40 bg-danger/10 px-2.5 py-1.5 text-[0.68rem] text-danger">
                    Bu işlem ilanı siler. Panelden geri alabilirsin.
                  </p>
                )}

                <button
                  type="button"
                  onClick={run}
                  disabled={running}
                  className="btn btn-primary mt-3 h-10 w-full text-sm"
                >
                  {running ? <Spinner /> : <CheckIcon width={15} height={15} />} Çalıştır
                </button>
              </div>
            )}

            {error && (
              <p className="mt-3 rounded-lg border border-danger/40 bg-danger/10 px-3 py-2 text-[0.7rem] leading-relaxed text-danger">
                {error}
              </p>
            )}
          </section>

          {result && (
            <section className="mt-3 card p-4">
              <div className="flex items-center justify-between gap-2">
                <h2 className="text-sm font-bold">3. Sonuç</h2>
                <button
                  type="button"
                  onClick={copyResult}
                  className="btn btn-ghost h-8 px-2.5 text-[0.7rem]"
                >
                  {copied ? <CheckIcon width={13} height={13} /> : <CopyIcon width={13} height={13} />}
                  {copied ? "Kopyalandı" : "Kopyala"}
                </button>
              </div>
              <p className="mt-1 text-[0.68rem] text-muted-2">
                Bu metni kopyalayıp yapay zekâya yapıştır; o da devam etsin.
              </p>
              <pre className="mt-2 max-h-72 overflow-auto whitespace-pre-wrap rounded-xl bg-black/40 p-3 text-[0.72rem] leading-relaxed text-text">
                {result}
              </pre>
            </section>
          )}

          <section className="mt-3 card p-4">
            <h2 className="text-sm font-bold">Hazır komutlar</h2>
            <div className="mt-2 flex flex-wrap gap-1.5">
              {[
                "whoami",
                "list_my_listings",
                "list_needs_reply",
                "auto_reply_run",
                "list_orders",
              ].map((item) => (
                <button
                  key={item}
                  type="button"
                  onClick={() => {
                    setCommandText(item);
                    setResult(null);
                    setError(null);
                  }}
                  className="chip px-2.5 py-1 font-mono text-[0.68rem]"
                >
                  {item}
                </button>
              ))}
            </div>
            <p className="mt-2 text-[0.68rem] leading-relaxed text-muted-2">
              Yapay zekâya şunu söyle: &quot;HTTP atamıyorsan bana{" "}
              <code>site/ai/#komut</code> biçiminde bağlantı ver.&quot; Örnek:{" "}
              <code>ai/#update_price?price=300000</code>
            </p>
          </section>
        </>
      )}

      <p className="mt-4 flex items-start gap-1.5 text-[0.66rem] leading-relaxed text-muted-2">
        <XIcon width={12} height={12} className="mt-0.5 shrink-0" />
        Anahtarını kimseye gönderme. Bu sayfa yalnızca senin tarayıcında çalışır; her onayı sen verirsin.
      </p>
    </main>
  );
}
