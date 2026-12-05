"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { Spinner } from "@/components/ui/spinner";
import { RichEditor, htmlToPlain } from "@/components/rich-text/rich-editor";
import { frames as allFrames } from "@/lib/frames";
import { BOT_AVATAR, BOT_ID } from "@/lib/bot";
import { TakipKazanPanel } from "@/components/panel/takip-kazan-panel";
import { CheckIcon, TrashIcon, UsersIcon } from "@/components/icons";

/* ------------------------------------------------------------------ */
/*  Tipler                                                             */
/* ------------------------------------------------------------------ */

type SubTab = "dm" | "sent" | "survey" | "question" | "gift" | "follow" | "profile";

type BotMessageRow = {
  id: string;
  kind: string;
  body: string;
  meta: Record<string, unknown> | null;
  created_at: string;
  target_username: string;
};

type SurveyRow = {
  id: string;
  title: string;
  ends_at: string;
  results_sent: boolean;
  targets: number;
  votes: number;
  created_at: string;
};

type Voter = {
  user_id: string;
  username: string;
  option_index: number;
  tags: string[];
  role: string | null;
  at: string;
};

type SurveyReport = {
  id: string;
  title: string;
  body: string | null;
  options: string[];
  ends_at: string;
  results_sent: boolean;
  targets: number;
  voters: Voter[];
};

type QuestionRow = {
  id: string;
  title: string;
  ends_at: string;
  closed: boolean;
  targets: number;
  answers: number;
  created_at: string;
};

type QuestionAnswer = {
  username: string;
  answer: string;
  at: string;
};

type QuestionReport = {
  id: string;
  title: string;
  body: string;
  ends_at: string;
  closed: boolean;
  targets: number;
  total: number;
  answers: QuestionAnswer[];
};

type CampaignRow = {
  broadcast: string;
  kind: string;
  title: string;
  body: string;
  recipients: number;
  reads: number;
  created_at: string;
};

type GiftRow = {
  id: string;
  title: string;
  body: string | null;
  reward: Record<string, unknown> | null;
  winners: number;
  remaining: number;
  claims: number;
  created_at: string;
};

type MemberHit = { id: string; username: string };

/* ------------------------------------------------------------------ */
/*  Sabitler                                                           */
/* ------------------------------------------------------------------ */

const TAG_OPTIONS: { key: string; label: string }[] = [
  { key: "vip", label: "VIP" },
  { key: "premium", label: "Premium" },
  { key: "verified_seller", label: "Onaylı Satıcı" },
  { key: "moderator", label: "Moderatör" },
  { key: "owner", label: "Kurucu" },
];

const FRAME_OPTIONS: { key: string; label: string; category: string }[] = allFrames
  .filter((frame) => frame.slug !== "member")
  .map((frame) => ({ key: frame.slug, label: frame.name, category: frame.category }))
  .sort((a, b) =>
    a.category === b.category
      ? a.label.localeCompare(b.label, "tr")
      : a.category === "tag"
        ? -1
        : 1,
  );

const DURATIONS: { label: string; minutes: number }[] = [
  { label: "1 saat", minutes: 60 },
  { label: "6 saat", minutes: 360 },
  { label: "24 saat", minutes: 1440 },
  { label: "3 gün", minutes: 4320 },
  { label: "7 gün", minutes: 10080 },
];

const KIND_LABELS: Record<string, string> = {
  dm: "DM",
  survey: "Anket",
  survey_result: "Anket sonucu",
  gift: "Drop Gift",
  welcome: "Hoş geldin",
};

function formatDate(value: string | null | undefined): string {
  if (!value) return "-";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "-";
  return date.toLocaleString("tr-TR", { dateStyle: "short", timeStyle: "short" });
}

/* ------------------------------------------------------------------ */
/*  Panel                                                              */
/* ------------------------------------------------------------------ */

export function BotPanel() {
  const client = useMemo(() => getSupabaseBrowserClient(), []);
  const [sub, setSub] = useState<SubTab>("dm");
  const [busy, setBusy] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  function clear() {
    setNotice(null);
    setError(null);
  }

  const call = useCallback(async function callRpc<T>(
    fn: string,
    args?: Record<string, unknown>,
  ): Promise<T | null> {
    if (!client) return null;
    const { data, error: rpcError } = await client.rpc(fn, args ?? {});
    if (rpcError) {
      setError(rpcError.message);
      return null;
    }
    return (data ?? null) as T | null;
  }, [client, setError]);

  const subTabs: { key: SubTab; label: string }[] = [
    { key: "dm", label: "DM Gönder" },
    { key: "sent", label: "Gönderilenler" },
    { key: "survey", label: "Anket" },
    { key: "question", label: "Soru Sor" },
    { key: "gift", label: "Drop Gift" },
    { key: "follow", label: "Takip Et · Kazan" },
    { key: "profile", label: "Bot Profili" },
  ];

  return (
    <div>
      <div className="card p-4">
        <div className="flex items-center gap-2.5">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img
            src="/Cpmsatis/lumi-bot.png"
            alt="Lumi Bot"
            className="h-11 w-11 rounded-xl border border-[#8b5cf6]/40 object-cover"
          />
          <div className="min-w-0">
            <h2 className="text-sm font-bold">Lumi Bot Yönetimi</h2>
            <p className="text-[0.68rem] text-muted-2">
              Bot mesajları, anketler ve hediyeler — yalnızca kurucu.
            </p>
          </div>
        </div>
        <div className="mt-3 flex gap-1.5 overflow-x-auto pb-1">
          {subTabs.map((item) => (
            <button
              key={item.key}
              type="button"
              onClick={() => {
                setSub(item.key);
                clear();
              }}
              className={`chip whitespace-nowrap ${sub === item.key ? "chip-active" : ""}`}
            >
              {item.label}
            </button>
          ))}
        </div>
      </div>

      {(notice || error) && (
        <div
          className={`mt-3 rounded-xl border px-3.5 py-2.5 text-xs ${
            error
              ? "border-danger/40 bg-danger/10 text-[#ffb3bb]"
              : "border-mint/40 bg-mint/10 text-mint"
          }`}
        >
          {error ?? notice}
        </div>
      )}

      {sub === "dm" && <DmComposer client={client} call={call} setBusy={setBusy} busy={busy} setNotice={setNotice} clear={clear} />}
      {sub === "sent" && <SentList client={client} call={call} setNotice={setNotice} setError={setError} />}
      {sub === "survey" && <SurveyPanel client={client} call={call} setBusy={setBusy} busy={busy} setNotice={setNotice} setError={setError} />}
      {sub === "question" && <QuestionPanel client={client} call={call} setBusy={setBusy} busy={busy} setNotice={setNotice} setError={setError} />}
      {sub === "gift" && <GiftPanel client={client} call={call} setBusy={setBusy} busy={busy} setNotice={setNotice} setError={setError} />}
      {sub === "follow" && <TakipKazanPanel />}
      {sub === "profile" && <BotProfilePanel client={client} call={call} setNotice={setNotice} setError={setError} />}
    </div>
  );
}

/* ------------------------------------------------------------------ */
/*  Görsel yükleme                                                     */
/* ------------------------------------------------------------------ */

type Supa = ReturnType<typeof getSupabaseBrowserClient>;

async function uploadBotImage(
  client: Supa,
  file: File,
  onError: (message: string) => void,
): Promise<string | null> {
  if (!client) return null;
  if (file.size > 8 * 1024 * 1024) {
    onError("Görsel 8 MB'tan büyük olamaz.");
    return null;
  }
  const { data: authData } = await client.auth.getUser();
  const uid = authData.user?.id;
  if (!uid) {
    onError("Görsel yüklemek için giriş yapmalısın.");
    return null;
  }
  const extension = (file.name.split(".").pop() || "jpg").toLowerCase();
  // Storage politikası ilk klasörün kullanıcı kimliği olmasını şart koşuyor.
  const path = `${uid}/bot/${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${extension}`;
  const { error } = await client.storage
    .from("listing-images")
    .upload(path, file, { contentType: file.type || "image/jpeg", upsert: false });
  if (error) {
    onError(`Görsel yüklenemedi: ${error.message}`);
    return null;
  }
  return client.storage.from("listing-images").getPublicUrl(path).data.publicUrl;
}

/* ------------------------------------------------------------------ */
/*  DM gönder                                                          */
/* ------------------------------------------------------------------ */

type CallFn = <T>(fn: string, args?: Record<string, unknown>) => Promise<T | null>;

function DmComposer({
  client,
  call,
  busy,
  setBusy,
  setNotice,
  clear,
}: {
  client: Supa;
  call: CallFn;
  busy: string | null;
  setBusy: (value: string | null) => void;
  setNotice: (value: string | null) => void;
  clear: () => void;
}) {
  const [scope, setScope] = useState<"all" | "tags" | "one">("all");
  const [tags, setTags] = useState<string[]>([]);
  const [query, setQuery] = useState("");
  const [hits, setHits] = useState<MemberHit[]>([]);
  const [picked, setPicked] = useState<MemberHit | null>(null);
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [image, setImage] = useState<string | null>(null);
  const [uploading, setUploading] = useState(false);
  const [buttonLabel, setButtonLabel] = useState("");
  const [buttonUrl, setButtonUrl] = useState("");
  const [buttonColor, setButtonColor] = useState("#f97316");
  const [scheduleAt, setScheduleAt] = useState("");
  const [localError, setLocalError] = useState<string | null>(null);

  async function search() {
    if (!client || query.trim().length < 2) return;
    const { data, error } = await client
      .from("profiles")
      .select("id, username")
      .ilike("username", `%${query.trim()}%`)
      .neq("is_bot", true)
      .limit(8);
    if (error) {
      setLocalError(error.message);
      return;
    }
    setLocalError(null);
    setHits((data ?? []) as MemberHit[]);
  }

  function toggleTag(key: string) {
    setTags((prev) => (prev.includes(key) ? prev.filter((item) => item !== key) : [...prev, key]));
  }

  async function send() {
    clear();
    setLocalError(null);
    const hasText = htmlToPlain(body).length > 0;
    const hasButton = buttonLabel.trim().length > 0 && buttonUrl.trim().length > 0;
    if (!hasText && !hasButton) {
      setLocalError("Mesaj ya da buton yazmalısın.");
      return;
    }
    if (buttonLabel.trim().length > 0 && buttonUrl.trim().length === 0) {
      setLocalError("Butona bir bağlantı adresi gir.");
      return;
    }
    if (scope === "tags" && tags.length === 0) {
      setLocalError("En az bir tag seç.");
      return;
    }
    if (scope === "one" && !picked) {
      setLocalError("Bir kişi seç.");
      return;
    }
    setBusy("dm");
    const count = await call<number>("bot_dm", {
      p_scope: scope,
      p_tags: scope === "tags" ? tags : [],
      p_user: scope === "one" ? picked?.id ?? null : null,
      p_title: title,
      p_body: body,
      p_image: image ?? "",
      p_button: hasButton
        ? { label: buttonLabel.trim(), url: buttonUrl.trim(), color: buttonColor }
        : null,
      p_schedule_at: scheduleAt ? new Date(scheduleAt).toISOString() : null,
    });
    setBusy(null);
    if (count === null) return;
    setNotice(
      count === -1 ? "Gönderim zamanlandı." : `${count} kişiye bot mesajı gönderildi.`,
    );
    setTitle("");
    setBody("");
    setImage(null);
    setButtonLabel("");
    setButtonUrl("");
    setScheduleAt("");
    setPicked(null);
    setHits([]);
    setQuery("");
  }

  return (
    <div className="mt-3 card p-4">
      <h3 className="text-sm font-bold">Bot DM Gönder</h3>
      <p className="mt-1 text-[0.68rem] leading-relaxed text-muted-2">
        Mesaj Lumi Bot sohbetine düşer. Başlık, açıklama ve istersen görsel ekleyebilirsin.
      </p>

      <div className="mt-3 flex flex-wrap gap-1.5">
        {[
          { key: "all" as const, label: "Herkese" },
          { key: "tags" as const, label: "Tag'lere" },
          { key: "one" as const, label: "Tek kişiye" },
        ].map((item) => (
          <button
            key={item.key}
            type="button"
            onClick={() => setScope(item.key)}
            className={`chip ${scope === item.key ? "chip-active" : ""}`}
          >
            {item.label}
          </button>
        ))}
      </div>

      {scope === "tags" && (
        <div className="mt-2 flex flex-wrap gap-1.5">
          {TAG_OPTIONS.map((tag) => (
            <button
              key={tag.key}
              type="button"
              onClick={() => toggleTag(tag.key)}
              className={`rounded-full border px-2.5 py-1 text-[0.68rem] font-semibold transition ${
                tags.includes(tag.key)
                  ? "border-accent/60 bg-accent/15 text-accent"
                  : "border-line bg-white/4 text-muted"
              }`}
            >
              {tag.label}
            </button>
          ))}
        </div>
      )}

      {scope === "one" && (
        <div className="mt-2">
          <div className="flex gap-1.5">
            <input
              className="field h-10 flex-1 text-[0.8rem]"
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder="kullanıcı adı ara"
            />
            <button type="button" onClick={() => void search()} className="btn btn-ghost h-10 px-3 text-xs">
              Ara
            </button>
          </div>
          {picked && (
            <p className="mt-1.5 text-[0.7rem] text-accent">Seçili: @{picked.username}</p>
          )}
          {hits.length > 0 && (
            <div className="mt-1.5 space-y-1">
              {hits.map((hit) => (
                <button
                  key={hit.id}
                  type="button"
                  onClick={() => {
                    setPicked(hit);
                    setHits([]);
                  }}
                  className="flex w-full items-center justify-between rounded-lg border border-line bg-white/3 px-2.5 py-1.5 text-[0.75rem]"
                >
                  <span>@{hit.username}</span>
                  <CheckIcon width={13} height={13} className="text-accent" />
                </button>
              ))}
            </div>
          )}
        </div>
      )}

      <input
        className="field mt-3 text-[0.82rem]"
        value={title}
        onChange={(event) => setTitle(event.target.value)}
        maxLength={120}
        placeholder="Başlık (örn. Yeni özellik: Drop Gift)"
      />
      <div className="mt-2">
        <RichEditor
          value={body}
          onChange={setBody}
          placeholder="Mesaj metni… Kalın/italik, renk ve boyut araçlarını kullanabilirsin."
          minHeightClass="min-h-32"
        />
      </div>
      <p className="mt-1 text-right text-[0.6rem] text-muted-2">{htmlToPlain(body).length}/3500</p>

      <div className="mt-2 flex items-center gap-2">
        <label className="btn btn-ghost h-9 cursor-pointer px-3 text-[0.72rem]">
          {uploading ? <Spinner /> : image ? "Görseli değiştir" : "Görsel ekle"}
          <input
            type="file"
            accept="image/*"
            className="hidden"
            onChange={async (event) => {
              const file = event.target.files?.[0];
              event.target.value = "";
              if (!file || !client) return;
              setUploading(true);
              const url = await uploadBotImage(client, file, setLocalError);
              setUploading(false);
              if (url) setImage(url);
            }}
          />
        </label>
        {image && (
          <>
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={image} alt="" className="h-10 w-16 rounded-md object-cover" />
            <button
              type="button"
              onClick={() => setImage(null)}
              className="text-[0.68rem] text-danger"
            >
              kaldır
            </button>
          </>
        )}
      </div>

      <details className="mt-2 rounded-xl border border-line bg-white/3">
        <summary className="flex cursor-pointer select-none items-center justify-between gap-2 px-3 py-2.5 text-[0.72rem] font-semibold text-muted">
          <span>
            Butonlu link{" "}
            <span className="text-[0.62rem] font-normal text-muted-2">
              ({buttonLabel.trim() ? "açık" : "isteğe bağlı"})
            </span>
          </span>
          <span className="text-[0.7rem] text-muted-2">▾</span>
        </summary>
        <div className="space-y-2 border-t border-line px-2.5 py-2.5">
          <input
            className="field h-9 text-[0.78rem]"
            value={buttonLabel}
            onChange={(event) => setButtonLabel(event.target.value)}
            maxLength={40}
            placeholder="Buton yazısı (örn. İlan Ver)"
          />
          <input
            className="field h-9 text-[0.78rem]"
            value={buttonUrl}
            onChange={(event) => setButtonUrl(event.target.value)}
            maxLength={300}
            placeholder="Bağlantı (https://… veya /ilanlar)"
          />
          <div className="flex flex-wrap items-center gap-1.5">
            <span className="text-[0.62rem] text-muted-2">Renk:</span>
            {["#f97316", "#8b5cf6", "#22c55e", "#3b82f6", "#ef4444", "#0ea5e9"].map((color) => (
              <button
                key={color}
                type="button"
                onClick={() => setButtonColor(color)}
                aria-label={`Buton rengi ${color}`}
                className={`h-6 w-6 rounded-full border-2 ${
                  buttonColor === color ? "border-white" : "border-transparent"
                }`}
                style={{ backgroundColor: color }}
              />
            ))}
          </div>
          {buttonLabel.trim() !== "" && (
            <p
              className="rounded-lg px-3 py-2 text-center text-[0.75rem] font-extrabold text-white"
              style={{ backgroundColor: buttonColor }}
            >
              {buttonLabel}
            </p>
          )}
        </div>
      </details>

      <details className="mt-2 rounded-xl border border-line bg-white/3">
        <summary className="flex cursor-pointer select-none items-center justify-between gap-2 px-3 py-2.5 text-[0.72rem] font-semibold text-muted">
          <span>
            İleri tarih{" "}
            <span className="text-[0.62rem] font-normal text-muted-2">
              ({scheduleAt ? "zamanlandı" : "hemen gönder"})
            </span>
          </span>
          <span className="text-[0.7rem] text-muted-2">▾</span>
        </summary>
        <div className="border-t border-line px-2.5 py-2.5">
          <input
            type="datetime-local"
            className="field h-9 text-[0.78rem]"
            value={scheduleAt}
            onChange={(event) => setScheduleAt(event.target.value)}
          />
          {scheduleAt && (
            <button
              type="button"
              onClick={() => setScheduleAt("")}
              className="mt-1 text-[0.66rem] text-danger"
            >
              Zamanlamayı kaldır
            </button>
          )}
        </div>
      </details>

      {localError && <p className="mt-2 text-[0.7rem] text-danger">{localError}</p>}

      <button
        type="button"
        onClick={() => void send()}
        disabled={busy === "dm"}
        className="btn btn-primary mt-3 h-10 w-full text-sm"
      >
        {busy === "dm" ? <Spinner /> : "Bot Mesajını Gönder"}
      </button>
    </div>
  );
}

/* ------------------------------------------------------------------ */
/*  Gönderilenler                                                      */
/* ------------------------------------------------------------------ */

function SentList({
  client,
  call,
  setNotice,
  setError,
}: {
  client: Supa;
  call: CallFn;
  setNotice: (value: string | null) => void;
  setError: (value: string | null) => void;
}) {
  const [rows, setRows] = useState<CampaignRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [confirmKey, setConfirmKey] = useState<string | null>(null);
  const [deleting, setDeleting] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    const data = await call<CampaignRow[]>("bot_campaigns_list");
    setRows(data ?? []);
    setLoading(false);
  }, [call]);

  useEffect(() => {
    void load();
  }, [load]);

  async function remove(key: string) {
    if (!client) return;
    setDeleting(key);
    const { error: rpcError } = await client.rpc("bot_delete_broadcast", { p_key: key });
    setDeleting(null);
    setConfirmKey(null);
    if (rpcError) {
      setError(rpcError.message);
      return;
    }
    setNotice("Gönderim herkesten kaldırıldı.");
    void load();
  }

  return (
    <div className="mt-3 card p-4">
      <div className="flex items-center justify-between gap-2">
        <div>
          <h3 className="text-sm font-bold">Gönderilenler</h3>
          <p className="mt-0.5 text-[0.68rem] leading-relaxed text-muted-2">
            Her gönderim tek satırda görünür. Silince mesaj <b>herkesten</b> kalkar.
          </p>
        </div>
        <button type="button" onClick={() => void load()} className="btn btn-ghost h-8 px-2.5 text-[0.68rem]">
          Yenile
        </button>
      </div>

      {loading ? (
        <p className="py-8 text-center text-xs text-muted-2">Yükleniyor…</p>
      ) : rows.length === 0 ? (
        <p className="py-8 text-center text-xs text-muted-2">Henüz gönderim yok.</p>
      ) : (
        <div className="mt-2 space-y-1.5">
          {rows.map((row) => {
            const confirming = confirmKey === row.broadcast;
            const busyRow = deleting === row.broadcast;
            return (
              <div key={row.broadcast} className="rounded-xl border border-line bg-white/3 p-2.5">
                <div className="flex flex-wrap items-center gap-1.5">
                  <span className="rounded-full bg-white/8 px-1.5 py-0.5 text-[0.58rem] font-bold text-muted">
                    {KIND_LABELS[row.kind] ?? row.kind}
                  </span>
                  <span className="text-[0.6rem] text-muted-2">{formatDate(row.created_at)}</span>
                  <span className="text-[0.62rem] font-semibold text-accent">
                    {row.recipients} kişiye
                  </span>
                  <span className="text-[0.62rem] text-muted-2">
                    {row.reads ?? 0} okundu
                  </span>
                </div>
                {row.title && (
                  <p className="mt-1 truncate text-[0.78rem] font-semibold">{row.title}</p>
                )}
                <p className="mt-0.5 line-clamp-2 text-[0.7rem] text-muted-2">{row.body}</p>

                <div className="mt-1.5 flex items-center justify-end gap-1.5">
                  {confirming ? (
                    <>
                      <span className="text-[0.64rem] text-muted">Emin misin?</span>
                      <button
                        type="button"
                        onClick={() => void remove(row.broadcast)}
                        disabled={busyRow}
                        className="rounded-md border border-danger/50 bg-danger/15 px-2 py-0.5 text-[0.62rem] font-semibold text-[#ffb3bb]"
                      >
                        {busyRow ? <Spinner /> : "Evet, herkesten kaldır"}
                      </button>
                      <button
                        type="button"
                        onClick={() => setConfirmKey(null)}
                        className="rounded-md border border-line bg-white/4 px-2 py-0.5 text-[0.62rem] text-muted"
                      >
                        Vazgeç
                      </button>
                    </>
                  ) : (
                    <button
                      type="button"
                      onClick={() => setConfirmKey(row.broadcast)}
                      className="flex items-center gap-1 rounded-md border border-danger/40 bg-danger/10 px-2 py-0.5 text-[0.62rem] font-semibold text-[#ffb3bb]"
                    >
                      <TrashIcon width={11} height={11} /> Herkesten kaldır
                    </button>
                  )}
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

/* ------------------------------------------------------------------ */
/*  Anket                                                              */
/* ------------------------------------------------------------------ */

function SurveyPanel({
  client,
  call,
  busy,
  setBusy,
  setNotice,
  setError,
}: {
  client: Supa;
  call: CallFn;
  busy: string | null;
  setBusy: (value: string | null) => void;
  setNotice: (value: string | null) => void;
  setError: (value: string | null) => void;
}) {
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [options, setOptions] = useState<string[]>(["", ""]);
  const [images, setImages] = useState<string[]>([]);
  const [durationValue, setDurationValue] = useState(24);
  const [durationUnit, setDurationUnit] = useState<"hour" | "day">("hour");
  const [scheduleAt, setScheduleAt] = useState("");
  const [allUsers, setAllUsers] = useState(true);
  const [tags, setTags] = useState<string[]>([]);
  const [uploading, setUploading] = useState(false);
  const [localError, setLocalError] = useState<string | null>(null);
  const [list, setList] = useState<SurveyRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [report, setReport] = useState<SurveyReport | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    const data = await call<SurveyRow[]>("bot_surveys_list");
    setList(data ?? []);
    setLoading(false);
  }, [call]);

  useEffect(() => {
    void load();
  }, [load]);

  function setOption(index: number, value: string) {
    setOptions((prev) => prev.map((item, i) => (i === index ? value : item)));
  }

  async function create() {
    setNotice(null);
    setError(null);
    setLocalError(null);
    const clean = options.map((item) => item.trim()).filter(Boolean);
    if (!title.trim()) return setLocalError("Anket başlığı gerekli.");
    if (clean.length < 2) return setLocalError("En az 2 seçenek gir.");
    if (clean.length > 6) return setLocalError("En fazla 6 seçenek girebilirsin.");
    if (!allUsers && tags.length === 0) return setLocalError("Tag seçmelisin.");

    const minutes = Math.max(
      5,
      Math.min(20160, Math.round(durationValue) * (durationUnit === "day" ? 1440 : 60)),
    );
    setBusy("survey");
    const id = await call<string>("bot_survey_create", {
      p_title: title.trim(),
      p_body: body,
      p_images: images,
      p_options: clean,
      p_minutes: minutes,
      p_tags: allUsers ? [] : tags,
      p_schedule_at: scheduleAt ? new Date(scheduleAt).toISOString() : null,
    });
    setBusy(null);
    if (!id) return;
    setNotice(
      id === "00000000-0000-0000-0000-000000000001"
        ? "Anket zamanlandı."
        : "Anket oluşturuldu ve seçilen kişilere gönderildi.",
    );
    setScheduleAt("");
    setTitle("");
    setBody("");
    setOptions(["", ""]);
    setImages([]);
    setAllUsers(true);
    setTags([]);
    void load();
  }

  async function openReport(id: string) {
    setError(null);
    const data = await call<SurveyReport>("bot_survey_report", { p_survey: id });
    if (data) setReport(data);
  }

  async function finalize(id: string) {
    setNotice(null);
    setError(null);

    type FinalizeResult = {
      ok: boolean;
      error?: string;
      sent?: number;
      total?: number;
      forced?: boolean;
      ends_at?: string;
    };

    let data = await call<FinalizeResult>("bot_survey_finalize", { p_survey: id });
    if (!data) return;

    if (data.error === "still_open") {
      const confirmed = window.confirm(
        "Anket hâlâ açık. Süre şimdi bitirilip sonuçlar gönderilsin mi?",
      );
      if (!confirmed) return;
      data = await call<FinalizeResult>("bot_survey_finalize", { p_survey: id, p_force: true });
      if (!data) return;
    }

    if (data.error === "already_sent") {
      setNotice("Bu anketin sonuçları daha önce gönderildi.");
      void load();
      return;
    }
    if (data.error === "not_found") {
      setError("Anket bulunamadı (silinmiş olabilir).");
      void load();
      return;
    }
    if (!data.ok) {
      setError("Sonuçlar gönderilemedi. Tekrar dene.");
      return;
    }

    setNotice(
      `${data.sent ?? 0} kişiye sonuç mesajı gönderildi.${data.forced ? " (anket şimdi kapatıldı)" : ""}`,
    );
    void load();
  }

  async function remove(id: string) {
    if (!client) return;
    const { error: rpcError } = await client.rpc("bot_survey_delete", { p_survey: id });
    if (rpcError) return setError(rpcError.message);
    setNotice("Anket ve mesajları silindi.");
    setReport(null);
    void load();
  }

  return (
    <div className="mt-3 space-y-3">
      <div className="card p-4">
        <h3 className="text-sm font-bold">Yeni Anket</h3>
        <p className="mt-1 text-[0.68rem] text-muted-2">
          Anket Lumi Bot sohbetine düşer; süre bitince sonuçlar otomatik mesaj olarak gider.
        </p>

        <input
          className="field mt-3 text-[0.82rem]"
          value={title}
          onChange={(event) => setTitle(event.target.value)}
          maxLength={120}
          placeholder="Anket başlığı"
        />
        <div className="mt-2">
          <RichEditor
            value={body}
            onChange={setBody}
            placeholder="Anket açıklaması (istersen boş bırak)"
            minHeightClass="min-h-24"
          />
        </div>

        <div className="mt-3">
          <p className="text-[0.7rem] font-semibold text-muted">Seçenekler (2–6)</p>
          <div className="mt-1.5 space-y-1.5">
            {options.map((option, index) => (
              <div key={index} className="flex gap-1.5">
                <input
                  className="field h-9 flex-1 text-[0.78rem]"
                  value={option}
                  onChange={(event) => setOption(index, event.target.value)}
                  maxLength={80}
                  placeholder={`${index + 1}. seçenek`}
                />
                {options.length > 2 && (
                  <button
                    type="button"
                    onClick={() => setOptions((prev) => prev.filter((_, i) => i !== index))}
                    className="grid h-9 w-9 place-items-center rounded-lg border border-line text-muted"
                    aria-label="Seçeneği kaldır"
                  >
                    <TrashIcon width={13} height={13} />
                  </button>
                )}
              </div>
            ))}
          </div>
          {options.length < 6 && (
            <button
              type="button"
              onClick={() => setOptions((prev) => [...prev, ""])}
              className="mt-1.5 text-[0.7rem] font-semibold text-accent"
            >
              + Seçenek ekle
            </button>
          )}
        </div>

        <div className="mt-3">
          <p className="text-[0.7rem] font-semibold text-muted">Görseller (en fazla 3, isteğe bağlı)</p>
          <div className="mt-1.5 flex flex-wrap items-center gap-2">
            {images.map((src) => (
              <span key={src} className="relative">
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img src={src} alt="" className="h-14 w-20 rounded-lg object-cover" />
                <button
                  type="button"
                  onClick={() => setImages((prev) => prev.filter((item) => item !== src))}
                  className="absolute -right-1.5 -top-1.5 grid h-5 w-5 place-items-center rounded-full bg-danger text-[0.6rem] font-bold text-white"
                  aria-label="Görseli kaldır"
                >
                  ×
                </button>
              </span>
            ))}
            {images.length < 3 && (
              <label className="grid h-14 w-20 cursor-pointer place-items-center rounded-lg border border-dashed border-line text-[0.62rem] text-muted-2">
                {uploading ? <Spinner /> : "+ Görsel"}
                <input
                  type="file"
                  accept="image/*"
                  className="hidden"
                  onChange={async (event) => {
                    const file = event.target.files?.[0];
                    event.target.value = "";
                    if (!file || !client) return;
                    setUploading(true);
                    const url = await uploadBotImage(client, file, setLocalError);
                    setUploading(false);
                    if (url) setImages((prev) => [...prev, url]);
                  }}
                />
              </label>
            )}
          </div>
        </div>

        <div className="mt-3 grid gap-2 sm:grid-cols-2">
          <div className="text-[0.7rem] font-semibold text-muted">
            Süre
            <div className="mt-1 flex gap-1.5">
              <input
                type="number"
                min={1}
                max={336}
                value={durationValue}
                onChange={(event) => setDurationValue(Number(event.target.value) || 1)}
                className="field h-9 w-20 text-[0.78rem]"
                aria-label="Anket süresi"
              />
              <select
                className="field h-9 flex-1 text-[0.78rem]"
                value={durationUnit}
                onChange={(event) => setDurationUnit(event.target.value as "hour" | "day")}
                aria-label="Süre birimi"
              >
                <option value="hour">saat</option>
                <option value="day">gün</option>
              </select>
            </div>
          </div>
          <div className="text-[0.7rem] font-semibold text-muted">
            Kime
            <div className="mt-1 flex gap-1.5">
              <button
                type="button"
                onClick={() => setAllUsers(true)}
                className={`chip ${allUsers ? "chip-active" : ""}`}
              >
                Herkese
              </button>
              <button
                type="button"
                onClick={() => setAllUsers(false)}
                className={`chip ${!allUsers ? "chip-active" : ""}`}
              >
                Tag'lere
              </button>
            </div>
          </div>
        </div>

        {!allUsers && (
          <div className="mt-2 flex flex-wrap gap-1.5">
            {TAG_OPTIONS.map((tag) => (
              <button
                key={tag.key}
                type="button"
                onClick={() =>
                  setTags((prev) =>
                    prev.includes(tag.key) ? prev.filter((item) => item !== tag.key) : [...prev, tag.key],
                  )
                }
                className={`rounded-full border px-2.5 py-1 text-[0.68rem] font-semibold ${
                  tags.includes(tag.key)
                    ? "border-accent/60 bg-accent/15 text-accent"
                    : "border-line bg-white/4 text-muted"
                }`}
              >
                {tag.label}
              </button>
            ))}
          </div>
        )}

        <details className="mt-2 rounded-xl border border-line bg-white/3">
          <summary className="flex cursor-pointer select-none items-center justify-between gap-2 px-3 py-2.5 text-[0.72rem] font-semibold text-muted">
            <span>
              İleri tarih{" "}
              <span className="text-[0.62rem] font-normal text-muted-2">
                ({scheduleAt ? "zamanlandı" : "hemen gönder"})
              </span>
            </span>
            <span className="text-[0.7rem] text-muted-2">▾</span>
          </summary>
          <div className="border-t border-line px-2.5 py-2.5">
            <input
              type="datetime-local"
              className="field h-9 text-[0.78rem]"
              value={scheduleAt}
              onChange={(event) => setScheduleAt(event.target.value)}
            />
            {scheduleAt && (
              <button
                type="button"
                onClick={() => setScheduleAt("")}
                className="mt-1 text-[0.66rem] text-danger"
              >
                Zamanlamayı kaldır
              </button>
            )}
          </div>
        </details>

        {localError && <p className="mt-2 text-[0.7rem] text-danger">{localError}</p>}

        <button
          type="button"
          onClick={() => void create()}
          disabled={busy === "survey"}
          className="btn btn-primary mt-3 h-10 w-full text-sm"
        >
          {busy === "survey" ? <Spinner /> : "Anketi Gönder"}
        </button>
      </div>

      <div className="card p-4">
        <div className="flex items-center justify-between">
          <h3 className="text-sm font-bold">Anketler</h3>
          <button type="button" onClick={() => void load()} className="btn btn-ghost h-8 px-2.5 text-[0.68rem]">
            Yenile
          </button>
        </div>

        {loading ? (
          <p className="py-6 text-center text-xs text-muted-2">Yükleniyor…</p>
        ) : list.length === 0 ? (
          <p className="py-6 text-center text-xs text-muted-2">Henüz anket yok.</p>
        ) : (
          <div className="mt-2 space-y-1.5">
            {list.map((item) => {
              const open = new Date(item.ends_at).getTime() > Date.now();
              return (
                <div key={item.id} className="rounded-xl border border-line bg-white/3 p-2.5">
                  <div className="flex items-start justify-between gap-2">
                    <p className="min-w-0 flex-1 text-[0.8rem] font-semibold">{item.title}</p>
                    <span
                      className={`shrink-0 rounded-full px-1.5 py-0.5 text-[0.58rem] font-bold ${
                        open ? "bg-mint/15 text-mint" : "bg-white/8 text-muted-2"
                      }`}
                    >
                      {open ? "Açık" : "Bitti"}
                    </span>
                  </div>
                  <p className="mt-0.5 text-[0.64rem] text-muted-2">
                    {item.votes}/{item.targets} oy · bitiş {formatDate(item.ends_at)}
                    {item.results_sent ? " · sonuç gönderildi" : ""}
                  </p>
                  <div className="mt-1.5 flex flex-wrap gap-1.5">
                    <button
                      type="button"
                      onClick={() => void openReport(item.id)}
                      className="rounded-md border border-accent/40 bg-accent/10 px-2 py-0.5 text-[0.62rem] font-semibold text-accent"
                    >
                      Analiz
                    </button>
                    <button
                      type="button"
                      onClick={() => void finalize(item.id)}
                      className="rounded-md border border-line bg-white/4 px-2 py-0.5 text-[0.62rem] font-semibold text-muted"
                    >
                      Sonuçları gönder
                    </button>
                    <button
                      type="button"
                      onClick={() => void remove(item.id)}
                      className="rounded-md border border-danger/40 bg-danger/10 px-2 py-0.5 text-[0.62rem] font-semibold text-[#ffb3bb]"
                    >
                      Sil
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </div>

      {report && <SurveyAnalysis report={report} onClose={() => setReport(null)} />}
    </div>
  );
}

function SurveyAnalysis({ report, onClose }: { report: SurveyReport; onClose: () => void }) {
  const total = report.voters.length;
  const counts = report.options.map(
    (_, index) => report.voters.filter((voter) => voter.option_index === index).length,
  );
  const tagGroups: { key: string; label: string; voters: Voter[] }[] = [
    { key: "all", label: "Tümü", voters: report.voters },
    {
      key: "vip",
      label: "VIP",
      voters: report.voters.filter((voter) => voter.tags.includes("vip")),
    },
    {
      key: "premium",
      label: "Premium",
      voters: report.voters.filter((voter) => voter.tags.includes("premium")),
    },
    {
      key: "verified_seller",
      label: "Onaylı Satıcı",
      voters: report.voters.filter(
        (voter) => voter.tags.includes("verified_seller") || voter.tags.includes("verified"),
      ),
    },
    {
      key: "moderator",
      label: "Moderatör",
      voters: report.voters.filter((voter) => voter.role === "moderator"),
    },
    {
      key: "owner",
      label: "Kurucu",
      voters: report.voters.filter((voter) => voter.role === "owner"),
    },
  ];

  return (
    <div className="card p-4">
      <div className="flex items-start justify-between gap-2">
        <div>
          <p className="text-[0.62rem] font-bold uppercase tracking-wider text-accent">Anket analizi</p>
          <h3 className="text-sm font-bold">{report.title}</h3>
          <p className="mt-0.5 text-[0.64rem] text-muted-2">
            {total} oy · {report.targets} kişiye gönderildi · {report.results_sent ? "sonuç gönderildi" : "sonuç bekliyor"}
          </p>
        </div>
        <button type="button" onClick={onClose} className="btn btn-ghost h-8 px-2.5 text-[0.68rem]">
          Kapat
        </button>
      </div>

      <div className="mt-3 space-y-2">
        {report.options.map((option, index) => {
          const count = counts[index];
          const pct = total > 0 ? Math.round((count / total) * 100) : 0;
          return (
            <div key={`${option}-${index}`}>
              <div className="flex items-center justify-between text-[0.74rem]">
                <span className="font-medium">{option}</span>
                <span className="font-bold text-accent">
                  {count} oy · %{pct}
                </span>
              </div>
              <div className="mt-0.5 h-2 overflow-hidden rounded-full bg-white/8">
                <div className="h-full rounded-full bg-gradient-to-r from-[#f97316] to-[#f59e0b]" style={{ width: `${pct}%` }} />
              </div>
            </div>
          );
        })}
      </div>

      <h4 className="mt-4 text-[0.76rem] font-bold">Tag kırılımı</h4>
      <div className="mt-1.5 overflow-x-auto">
        <table className="w-full min-w-[420px] text-left text-[0.68rem]">
          <thead className="text-muted-2">
            <tr>
              <th className="py-1 pr-2 font-semibold">Tag</th>
              <th className="py-1 pr-2 font-semibold">Kişi</th>
              {report.options.map((option, index) => (
                <th key={index} className="py-1 pr-2 font-semibold">
                  {option.length > 14 ? `${option.slice(0, 14)}…` : option}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {tagGroups.map((group) => {
              const groupTotal = group.voters.length;
              return (
                <tr key={group.key} className="border-t border-line/60">
                  <td className="py-1.5 pr-2 font-semibold">{group.label}</td>
                  <td className="py-1.5 pr-2 text-muted-2">{groupTotal}</td>
                  {report.options.map((_, index) => {
                    const count = group.voters.filter((voter) => voter.option_index === index).length;
                    const pct = groupTotal > 0 ? Math.round((count / groupTotal) * 100) : 0;
                    return (
                      <td key={index} className="py-1.5 pr-2">
                        {count} · %{pct}
                      </td>
                    );
                  })}
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>

      <h4 className="mt-4 text-[0.76rem] font-bold">Oy verenler</h4>
      <div className="mt-1.5 max-h-64 space-y-1 overflow-y-auto">
        {report.voters.length === 0 ? (
          <p className="text-[0.68rem] text-muted-2">Henüz oy yok.</p>
        ) : (
          report.voters.map((voter) => (
            <div
              key={voter.user_id}
              className="flex items-center justify-between rounded-lg border border-line bg-white/3 px-2 py-1 text-[0.68rem]"
            >
              <span className="min-w-0 truncate">
                @{voter.username}
                {voter.role === "owner" ? " · kurucu" : voter.role === "moderator" ? " · mod" : ""}
              </span>
              <span className="shrink-0 text-muted-2">
                {report.options[voter.option_index] ?? "-"}
              </span>
            </div>
          ))
        )}
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------ */
/*  Drop Gift                                                          */
/* ------------------------------------------------------------------ */

function QuestionPanel({
  client,
  call,
  busy,
  setBusy,
  setNotice,
  setError,
}: {
  client: Supa;
  call: CallFn;
  busy: string | null;
  setBusy: (value: string | null) => void;
  setNotice: (value: string | null) => void;
  setError: (value: string | null) => void;
}) {
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [durationValue, setDurationValue] = useState(24);
  const [durationUnit, setDurationUnit] = useState<"hour" | "day">("hour");
  const [allUsers, setAllUsers] = useState(true);
  const [tags, setTags] = useState<string[]>([]);
  const [localError, setLocalError] = useState<string | null>(null);
  const [list, setList] = useState<QuestionRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [report, setReport] = useState<QuestionReport | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    const data = await call<QuestionRow[]>("bot_questions_list");
    setList(data ?? []);
    setLoading(false);
  }, [call]);

  useEffect(() => {
    void load();
  }, [load]);

  async function create() {
    setNotice(null);
    setError(null);
    setLocalError(null);
    if (!title.trim()) return setLocalError("Soru başlığı gerekli.");
    if (!allUsers && tags.length === 0) return setLocalError("Tag seçmelisin.");

    const minutes = Math.max(
      5,
      Math.min(20160, Math.round(durationValue) * (durationUnit === "day" ? 1440 : 60)),
    );
    setBusy("question");
    const id = await call<string>("bot_question_create", {
      p_title: title.trim(),
      p_body: body,
      p_minutes: minutes,
      p_tags: allUsers ? [] : tags,
    });
    setBusy(null);
    if (!id) return;
    setNotice("Soru gönderildi. Süre bitince herkese 'süre doldu' mesajı gider.");
    setTitle("");
    setBody("");
    setAllUsers(true);
    setTags([]);
    void load();
  }

  async function openReport(id: string) {
    setError(null);
    const data = await call<QuestionReport>("bot_question_report", { p_question: id });
    if (data) setReport(data);
  }

  async function remove(id: string) {
    if (!client) return;
    const { error: rpcError } = await client.rpc("bot_question_delete", { p_question: id });
    if (rpcError) return setError(rpcError.message);
    setNotice("Soru ve mesajları silindi.");
    setReport(null);
    void load();
  }

  return (
    <div className="mt-3 space-y-3">
      <div className="card p-4">
        <h3 className="text-sm font-bold">Yeni Soru</h3>
        <p className="mt-1 text-[0.68rem] text-muted-2">
          Soru Lumi Bot sohbetine düşer. Kişi kendi cevabını yazar; süre bitince bottan
          &quot;süre doldu&quot; mesajı gider.
        </p>

        <input
          className="field mt-3 text-[0.82rem]"
          value={title}
          onChange={(event) => setTitle(event.target.value)}
          maxLength={120}
          placeholder="Soru başlığı"
        />
        <div className="mt-2">
          <RichEditor
            value={body}
            onChange={setBody}
            placeholder="Açıklama (istersen boş bırak)"
            minHeightClass="min-h-24"
          />
        </div>

        <div className="mt-3 grid gap-2 sm:grid-cols-2">
          <div className="text-[0.7rem] font-semibold text-muted">
            Süre
            <div className="mt-1 flex gap-1.5">
              <input
                type="number"
                min={1}
                max={336}
                value={durationValue}
                onChange={(event) => setDurationValue(Number(event.target.value) || 1)}
                className="field h-9 w-20 text-[0.78rem]"
                aria-label="Soru süresi"
              />
              <select
                className="field h-9 flex-1 text-[0.78rem]"
                value={durationUnit}
                onChange={(event) => setDurationUnit(event.target.value as "hour" | "day")}
                aria-label="Süre birimi"
              >
                <option value="hour">saat</option>
                <option value="day">gün</option>
              </select>
            </div>
          </div>
          <div className="text-[0.7rem] font-semibold text-muted">
            Kime
            <div className="mt-1 flex gap-1.5">
              <button
                type="button"
                onClick={() => setAllUsers(true)}
                className={`chip ${allUsers ? "chip-active" : ""}`}
              >
                Herkese
              </button>
              <button
                type="button"
                onClick={() => setAllUsers(false)}
                className={`chip ${!allUsers ? "chip-active" : ""}`}
              >
                Tag&apos;lere
              </button>
            </div>
          </div>
        </div>

        {!allUsers && (
          <div className="mt-2 flex flex-wrap gap-1.5">
            {TAG_OPTIONS.map((tag) => (
              <button
                key={tag.key}
                type="button"
                onClick={() =>
                  setTags((prev) =>
                    prev.includes(tag.key) ? prev.filter((item) => item !== tag.key) : [...prev, tag.key],
                  )
                }
                className={`rounded-full border px-2.5 py-1 text-[0.68rem] font-semibold ${
                  tags.includes(tag.key)
                    ? "border-accent/60 bg-accent/15 text-accent"
                    : "border-line bg-white/4 text-muted"
                }`}
              >
                {tag.label}
              </button>
            ))}
          </div>
        )}

        {localError && <p className="mt-2 text-[0.7rem] text-danger">{localError}</p>}

        <button
          type="button"
          onClick={() => void create()}
          disabled={busy === "question"}
          className="btn btn-primary mt-3 h-10 w-full text-sm"
        >
          {busy === "question" ? <Spinner /> : "Soruyu Gönder"}
        </button>
      </div>

      <div className="card p-4">
        <div className="flex items-center justify-between">
          <h3 className="text-sm font-bold">Sorular</h3>
          <button type="button" onClick={() => void load()} className="btn btn-ghost h-8 px-2.5 text-[0.68rem]">
            Yenile
          </button>
        </div>

        {loading ? (
          <p className="py-6 text-center text-xs text-muted-2">Yükleniyor…</p>
        ) : list.length === 0 ? (
          <p className="py-6 text-center text-xs text-muted-2">Henüz soru yok.</p>
        ) : (
          <div className="mt-2 space-y-1.5">
            {list.map((item) => {
              const open = !item.closed && new Date(item.ends_at).getTime() > Date.now();
              const shown = report?.id === item.id ? report : null;
              return (
                <div key={item.id} className="rounded-xl border border-line bg-white/3 p-2.5">
                  <div className="flex items-start justify-between gap-2">
                    <p className="min-w-0 flex-1 text-[0.8rem] font-semibold">{item.title}</p>
                    <span
                      className={`shrink-0 rounded-full px-1.5 py-0.5 text-[0.58rem] font-bold ${
                        open ? "bg-mint/15 text-mint" : "bg-white/8 text-muted-2"
                      }`}
                    >
                      {open ? "Açık" : "Bitti"}
                    </span>
                  </div>
                  <p className="mt-0.5 text-[0.64rem] text-muted-2">
                    {item.answers}/{item.targets} cevap · bitiş {formatDate(item.ends_at)}
                    {item.closed ? " · süre doldu mesajı gönderildi" : ""}
                  </p>
                  <div className="mt-1.5 flex flex-wrap gap-1.5">
                    <button
                      type="button"
                      onClick={() => (shown ? setReport(null) : void openReport(item.id))}
                      className="rounded-md border border-accent/40 bg-accent/10 px-2 py-0.5 text-[0.62rem] font-semibold text-accent"
                    >
                      Cevaplar ({item.answers})
                    </button>
                    <button
                      type="button"
                      onClick={() => void remove(item.id)}
                      className="rounded-md border border-danger/40 bg-danger/10 px-2 py-0.5 text-[0.62rem] font-semibold text-[#ffb3bb]"
                    >
                      Sil
                    </button>
                  </div>

                  {shown && (
                    <div className="mt-2 space-y-1.5 rounded-lg border border-line bg-white/4 p-2">
                      {shown.answers.length === 0 ? (
                        <p className="text-[0.68rem] text-muted-2">Henüz cevap gelmedi.</p>
                      ) : (
                        shown.answers.map((entry, index) => (
                          <div key={`${entry.username}-${index}`} className="border-b border-line/60 pb-1.5 last:border-0 last:pb-0">
                            <p className="text-[0.64rem] font-semibold text-muted">
                              @{entry.username} · {formatDate(entry.at)}
                            </p>
                            <p className="mt-0.5 whitespace-pre-line text-[0.7rem] leading-relaxed text-muted-2">
                              {entry.answer}
                            </p>
                          </div>
                        ))
                      )}
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
}

function GiftPanel({
  client,
  call,
  busy,
  setBusy,
  setNotice,
  setError,
}: {
  client: Supa;
  call: CallFn;
  busy: string | null;
  setBusy: (value: string | null) => void;
  setNotice: (value: string | null) => void;
  setError: (value: string | null) => void;
}) {
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [winners, setWinners] = useState(1);
  const [reward, setReward] = useState({ vip: false, premium: false, moderator: false });
  const [frames, setFrames] = useState<string[]>([]);
  const [image, setImage] = useState<string | null>(null);
  const [uploading, setUploading] = useState(false);
  const [scheduleAt, setScheduleAt] = useState("");
  const [localError, setLocalError] = useState<string | null>(null);
  const [list, setList] = useState<GiftRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [openWinners, setOpenWinners] = useState<string | null>(null);
  const [winnerRows, setWinnerRows] = useState<
    Record<string, { username: string; won: boolean; at: string }[]>
  >({});

  const load = useCallback(async () => {
    setLoading(true);
    const data = await call<GiftRow[]>("bot_gifts_list");
    setList(data ?? []);
    setLoading(false);
  }, [call]);

  useEffect(() => {
    void load();
  }, [load]);

  async function create() {
    setNotice(null);
    setError(null);
    setLocalError(null);
    if (!title.trim()) return setLocalError("Başlık gerekli.");
    if (winners < 1) return setLocalError("En az 1 kişi olmalı.");
    if (!reward.vip && !reward.premium && !reward.moderator && frames.length === 0) {
      return setLocalError("En az bir ödül seç.");
    }
    setBusy("gift");
    const id = await call<string>("bot_gift_create", {
      p_title: title.trim(),
      p_body: body,
      p_winners: winners,
      p_reward: { ...reward, frames },
      p_image: image ?? "",
      p_schedule_at: scheduleAt ? new Date(scheduleAt).toISOString() : null,
    });
    setBusy(null);
    if (!id) return;
    setNotice(
      id === "00000000-0000-0000-0000-000000000001"
        ? "Drop Gift zamanlandı."
        : "Drop Gift herkese gönderildi.",
    );
    setScheduleAt("");
    setTitle("");
    setBody("");
    setWinners(1);
    setReward({ vip: false, premium: false, moderator: false });
    setFrames([]);
    setImage(null);
    void load();
  }

  async function toggleWinners(id: string) {
    if (openWinners === id) {
      setOpenWinners(null);
      return;
    }
    setOpenWinners(id);
    if (winnerRows[id]) return;
    const rows = await call<{ username: string; won: boolean; at: string }[]>("bot_gift_winners", {
      p_gift: id,
    });
    setWinnerRows((prev) => ({ ...prev, [id]: rows ?? [] }));
  }

  async function remove(id: string) {
    if (!client) return;
    const { error: rpcError } = await client.rpc("bot_gift_delete", { p_gift: id });
    if (rpcError) return setError(rpcError.message);
    setNotice("Drop Gift ve mesajı silindi.");
    void load();
  }

  return (
    <div className="mt-3 space-y-3">
      <div className="card p-4">
        <h3 className="text-sm font-bold">Drop Gift Gönder</h3>
        <p className="mt-1 text-[0.68rem] text-muted-2">
          Herkese gider. İlk yakalayan kazanır, ödül otomatik tanımlanır. Kişi başı tek tık.
        </p>

        <input
          className="field mt-3 text-[0.82rem]"
          value={title}
          onChange={(event) => setTitle(event.target.value)}
          maxLength={120}
          placeholder="Başlık (örn. Hafta sonu sürprizi)"
        />
        <div className="mt-2">
          <RichEditor
            value={body}
            onChange={setBody}
            placeholder="Açıklama…"
            minHeightClass="min-h-24"
          />
        </div>

        <div className="mt-2 flex items-center gap-2">
          <label className="btn btn-ghost h-9 cursor-pointer px-3 text-[0.72rem]">
            {uploading ? <Spinner /> : image ? "Fotoğrafı değiştir" : "Fotoğraf ekle"}
            <input
              type="file"
              accept="image/*"
              className="hidden"
              onChange={async (event) => {
                const file = event.target.files?.[0];
                event.target.value = "";
                if (!file || !client) return;
                setUploading(true);
                const url = await uploadBotImage(client, file, setLocalError);
                setUploading(false);
                if (url) setImage(url);
              }}
            />
          </label>
          {image && (
            <>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={image} alt="" className="h-10 w-16 rounded-md object-cover" />
              <button type="button" onClick={() => setImage(null)} className="text-[0.68rem] text-danger">
                kaldır
              </button>
            </>
          )}
        </div>

        <p className="mt-3 text-[0.7rem] font-semibold text-muted">Ödüller</p>
        <div className="mt-1.5 flex flex-wrap gap-1.5">
          {[
            { key: "premium" as const, label: "Premium" },
            { key: "vip" as const, label: "VIP" },
            { key: "moderator" as const, label: "Moderatör" },
          ].map((item) => (
            <button
              key={item.key}
              type="button"
              onClick={() => setReward((prev) => ({ ...prev, [item.key]: !prev[item.key] }))}
              className={`rounded-full border px-2.5 py-1 text-[0.68rem] font-semibold ${
                reward[item.key]
                  ? "border-[#f59e0b]/60 bg-[#f59e0b]/15 text-[#fcd34d]"
                  : "border-line bg-white/4 text-muted"
              }`}
            >
              {item.label}
            </button>
          ))}
        </div>

        <details className="mt-3 rounded-xl border border-line bg-white/3">
          <summary className="flex cursor-pointer select-none items-center justify-between gap-2 px-3 py-2.5 text-[0.72rem] font-semibold text-muted">
            <span>
              Çerçeve ödülü{" "}
              <span className="text-[0.62rem] font-normal text-muted-2">
                ({frames.length > 0 ? `${frames.length} seçili` : "isteğe bağlı"})
              </span>
            </span>
            <span className="text-[0.7rem] text-muted-2">▾</span>
          </summary>
          <div className="max-h-64 space-y-2 overflow-y-auto border-t border-line px-2.5 py-2">
            {["tag", "achievement"].map((category) => (
              <div key={category}>
                <p className="text-[0.6rem] font-bold uppercase tracking-wider text-muted-2">
                  {category === "tag" ? "Rozet çerçeveleri" : "Başarı çerçeveleri"}
                </p>
                <div className="mt-1 flex flex-wrap gap-1.5">
                  {FRAME_OPTIONS.filter((frame) => frame.category === category).map((frame) => (
                    <button
                      key={frame.key}
                      type="button"
                      onClick={() =>
                        setFrames((prev) =>
                          prev.includes(frame.key)
                            ? prev.filter((item) => item !== frame.key)
                            : [...prev, frame.key],
                        )
                      }
                      className={`rounded-full border px-2.5 py-1 text-[0.66rem] font-semibold ${
                        frames.includes(frame.key)
                          ? "border-[#a855f7]/60 bg-[#a855f7]/15 text-[#d8b4fe]"
                          : "border-line bg-white/4 text-muted"
                      }`}
                    >
                      {frame.label}
                    </button>
                  ))}
                </div>
              </div>
            ))}
          </div>
        </details>

        <label className="mt-3 block text-[0.7rem] font-semibold text-muted">
          Kaç kişiye verilecek
          <input
            type="number"
            min={1}
            max={5000}
            value={winners}
            onChange={(event) => setWinners(Math.max(1, Number(event.target.value) || 1))}
            className="field mt-1 h-9 w-28 text-[0.8rem]"
          />
        </label>

        <details className="mt-2 rounded-xl border border-line bg-white/3">
          <summary className="flex cursor-pointer select-none items-center justify-between gap-2 px-3 py-2.5 text-[0.72rem] font-semibold text-muted">
            <span>
              İleri tarih{" "}
              <span className="text-[0.62rem] font-normal text-muted-2">
                ({scheduleAt ? "zamanlandı" : "hemen gönder"})
              </span>
            </span>
            <span className="text-[0.7rem] text-muted-2">▾</span>
          </summary>
          <div className="border-t border-line px-2.5 py-2.5">
            <input
              type="datetime-local"
              className="field h-9 text-[0.78rem]"
              value={scheduleAt}
              onChange={(event) => setScheduleAt(event.target.value)}
            />
            {scheduleAt && (
              <button
                type="button"
                onClick={() => setScheduleAt("")}
                className="mt-1 text-[0.66rem] text-danger"
              >
                Zamanlamayı kaldır
              </button>
            )}
          </div>
        </details>

        {localError && <p className="mt-2 text-[0.7rem] text-danger">{localError}</p>}

        <button
          type="button"
          onClick={() => void create()}
          disabled={busy === "gift"}
          className="btn btn-primary mt-3 h-10 w-full text-sm"
        >
          {busy === "gift" ? <Spinner /> : "Drop Gifti Gönder"}
        </button>
      </div>

      <div className="card p-4">
        <div className="flex items-center justify-between">
          <h3 className="text-sm font-bold">Drop Giftler</h3>
          <button type="button" onClick={() => void load()} className="btn btn-ghost h-8 px-2.5 text-[0.68rem]">
            Yenile
          </button>
        </div>
        {loading ? (
          <p className="py-6 text-center text-xs text-muted-2">Yükleniyor…</p>
        ) : list.length === 0 ? (
          <p className="py-6 text-center text-xs text-muted-2">Henüz drop gift yok.</p>
        ) : (
          <div className="mt-2 space-y-1.5">
            {list.map((item) => (
              <div key={item.id} className="rounded-xl border border-line bg-white/3 p-2.5">
                <div className="flex items-start justify-between gap-2">
                  <p className="min-w-0 flex-1 text-[0.8rem] font-semibold">{item.title}</p>
                  <span className="shrink-0 rounded-full bg-[#f59e0b]/15 px-1.5 py-0.5 text-[0.58rem] font-bold text-[#fcd34d]">
                    {item.remaining > 0 ? `${item.remaining} kaldı` : "Tükendi"}
                  </span>
                </div>
                <p className="mt-0.5 text-[0.64rem] text-muted-2">
                  {item.claims}/{item.winners} kazanan · {formatDate(item.created_at)}
                </p>
                <div className="mt-1.5 flex items-center justify-between gap-1.5">
                  <button
                    type="button"
                    onClick={() => void toggleWinners(item.id)}
                    className="flex items-center gap-1 rounded-md border border-line bg-white/4 px-2 py-0.5 text-[0.62rem] font-semibold text-muted"
                  >
                    <UsersIcon width={11} height={11} /> Kazananlar ({item.claims})
                  </button>
                  <button
                    type="button"
                    onClick={() => void remove(item.id)}
                    className="rounded-md border border-danger/40 bg-danger/10 px-2 py-0.5 text-[0.62rem] font-semibold text-[#ffb3bb]"
                  >
                    Sil
                  </button>
                </div>

                {openWinners === item.id && (
                  <div className="mt-1.5 rounded-lg border border-line bg-black/20 p-2">
                    {(winnerRows[item.id] ?? []).length === 0 ? (
                      <p className="text-[0.64rem] text-muted-2">Henüz yakalayan yok.</p>
                    ) : (
                      <div className="max-h-40 space-y-1 overflow-y-auto">
                        {(winnerRows[item.id] ?? []).map((winner, index) => (
                          <div
                            key={`${winner.username}-${index}`}
                            className="flex items-center justify-between text-[0.66rem]"
                          >
                            <span className="text-muted">@{winner.username}</span>
                            <span className={winner.won ? "text-mint" : "text-muted-2"}>
                              {winner.won ? "kazandı" : "geç kaldı"} · {formatDate(winner.at)}
                            </span>
                          </div>
                        ))}
                      </div>
                    )}
                  </div>
                )}
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------ */
/*  Bot profili                                                        */
/* ------------------------------------------------------------------ */

function plainToHtml(text: string): string {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/\n/g, "<br />");
}

function BotProfilePanel({
  client,
  setNotice,
  setError,
}: {
  client: Supa;
  call: CallFn;
  setNotice: (value: string | null) => void;
  setError: (value: string | null) => void;
}) {
  const [loading, setLoading] = useState(true);
  const [username, setUsername] = useState("");
  const [avatar, setAvatar] = useState<string | null>(null);
  const [bio, setBio] = useState("");
  const [uploading, setUploading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [pinned, setPinned] = useState(false);
  const [pinBusy, setPinBusy] = useState(false);

  useEffect(() => {
    if (!client) return;
    void client.rpc("bot_pin_get").then(({ data }) => {
      setPinned(data === true);
    });
  }, [client]);

  async function togglePin() {
    if (!client) return;
    setPinBusy(true);
    const next = !pinned;
    const { error: rpcError } = await client.rpc("bot_pin_set", { p_pinned: next });
    setPinBusy(false);
    if (rpcError) {
      setError(rpcError.message);
      return;
    }
    setPinned(next);
    setNotice(next ? "Bot sohbet listesinin en üstüne sabitlendi." : "Sabitleme kaldırıldı.");
  }

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      if (!client) {
        setLoading(false);
        return;
      }
      const { data, error } = await client
        .from("profiles")
        .select("username, avatar_url, bio")
        .eq("id", BOT_ID)
        .maybeSingle();

      if (cancelled) return;
      if (error) setError(error.message);
      if (data) {
        setUsername((data.username as string | null) ?? "lumibot");
        setAvatar((data.avatar_url as string | null) ?? BOT_AVATAR);
        const raw = (data.bio as string | null) ?? "";
        setBio(raw.includes("<") ? raw : plainToHtml(raw));
      }
      setLoading(false);
    })();
    return () => {
      cancelled = true;
    };
  }, [client, setError]);

  async function save() {
    if (!client) return;
    setNotice(null);
    setError(null);
    setSaving(true);
    const { error: rpcError } = await client.rpc("bot_profile_update", {
      p_username: username,
      p_avatar: avatar ?? "",
      p_bio: bio,
    });
    setSaving(false);
    if (rpcError) {
      setError(rpcError.message);
      return;
    }
    setNotice("Bot profili güncellendi.");
  }

  if (loading) {
    return (
      <div className="mt-3 card p-4">
        <p className="py-8 text-center text-xs text-muted-2">Yükleniyor…</p>
      </div>
    );
  }

  return (
    <div className="mt-3 card p-4">
      <h3 className="text-sm font-bold">Bot Profili</h3>
      <p className="mt-1 text-[0.68rem] leading-relaxed text-muted-2">
        Sohbetlerde ve profil sayfasında görünen isim, fotoğraf ve açıklama.
      </p>

      <div className="mt-3 flex items-center gap-3">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img
          src={avatar || BOT_AVATAR}
          alt="Bot"
          className="h-16 w-16 rounded-2xl border border-[#8b5cf6]/40 object-cover"
        />
        <div className="flex flex-col gap-1.5">
          <label className="btn btn-ghost h-9 cursor-pointer px-3 text-[0.7rem]">
            {uploading ? <Spinner /> : "Fotoğrafı değiştir"}
            <input
              type="file"
              accept="image/*"
              className="hidden"
              onChange={async (event) => {
                const file = event.target.files?.[0];
                event.target.value = "";
                if (!file || !client) return;
                setUploading(true);
                const url = await uploadBotImage(client, file, setError);
                setUploading(false);
                if (url) setAvatar(url);
              }}
            />
          </label>
          {avatar && avatar !== BOT_AVATAR && (
            <button
              type="button"
              onClick={() => setAvatar(BOT_AVATAR)}
              className="text-left text-[0.66rem] text-danger"
            >
              Varsayılana dön
            </button>
          )}
        </div>
      </div>

      <label className="mt-3 block text-[0.7rem] font-semibold text-muted">
        Kullanıcı adı
        <input
          className="field mt-1 text-[0.82rem]"
          value={username}
          onChange={(event) => setUsername(event.target.value)}
          maxLength={20}
          placeholder="lumibot"
        />
      </label>
      <p className="mt-1 text-[0.62rem] text-muted-2">
        3–20 karakter: harf, rakam, alt çizgi ve nokta.
      </p>

      <p className="mt-3 text-[0.7rem] font-semibold text-muted">Açıklama</p>
      <div className="mt-1.5">
        <RichEditor
          value={bio}
          onChange={setBio}
          placeholder="Bot açıklaması… Kalın, renk, boyut araçlarını kullanabilirsin."
          minHeightClass="min-h-32"
        />
      </div>

      <button
        type="button"
        onClick={() => void save()}
        disabled={saving}
        className="btn btn-primary mt-3 h-10 w-full text-sm"
      >
        {saving ? <Spinner /> : "Bot Profilini Kaydet"}
      </button>

      <div className="mt-3 rounded-xl border border-line bg-white/3 p-3">
        <div className="flex items-center justify-between gap-3">
          <div className="min-w-0">
            <p className="text-[0.76rem] font-semibold">Botu en üste sabitle</p>
            <p className="mt-0.5 text-[0.64rem] leading-relaxed text-muted-2">
              Açıkken herkesin Mesajlar listesinde Lumi Bot ilk sırada durur. Kapalıyken normal
              sıralama (son mesaja göre) uygulanır.
            </p>
          </div>
          <button
            type="button"
            onClick={() => void togglePin()}
            disabled={pinBusy}
            aria-pressed={pinned}
            className={`relative h-7 w-12 shrink-0 rounded-full transition ${
              pinned ? "bg-accent" : "bg-white/12"
            }`}
          >
            <span
              className={`absolute top-1 h-5 w-5 rounded-full bg-white transition ${
                pinned ? "left-6" : "left-1"
              }`}
            />
          </button>
        </div>
      </div>
    </div>
  );
}
