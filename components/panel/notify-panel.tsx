"use client";

import { useEffect, useMemo, useState } from "react";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

type Mode = "top" | "app";

export function NotifyPanel() {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [mode, setMode] = useState<Mode>("top");
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [image, setImage] = useState("");
  const [everyone, setEveryone] = useState(true);
  const [target, setTarget] = useState("");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [topic, setTopic] = useState("cpmsatis-bildirim-0000");
  const [pushInfo, setPushInfo] = useState<string | null>(null);

  useEffect(() => {
    try {
      const saved = window.localStorage.getItem("cpmsatis.ntfy_topic");
      if (saved) {
        setTopic(saved);
        return;
      }
      const random = Math.random().toString(36).slice(2, 8);
      const fresh = `cpmsatis-${random}`;
      window.localStorage.setItem("cpmsatis.ntfy_topic", fresh);
      setTopic(fresh);
    } catch {
      /* yok say */
    }
  }, []);

  function saveTopic(value: string) {
    setTopic(value);
    try {
      window.localStorage.setItem("cpmsatis.ntfy_topic", value);
    } catch {
      /* yok say */
    }
  }

  /** Site kapalıyken de telefonun üstüne düşen bildirim (ntfy üzerinden). */
  async function pushToPhone(titleText: string, bodyText: string, imageUrl: string) {
    const clean = topic.trim().replace(/[^a-zA-Z0-9_-]/g, "");
    if (!clean) return "Konu adı boş.";
    try {
      const headers: Record<string, string> = {
        Title: titleText,
        Priority: "high",
        Tags: "bell",
      };
      if (bodyText) headers.Message = bodyText;
      if (imageUrl && /^https?:/i.test(imageUrl)) headers.Attach = imageUrl;

      const response = await fetch(`https://ntfy.sh/${clean}`, {
        method: "POST",
        headers,
      });
      return response.ok ? null : `Telefon bildirimi gönderilemedi (${response.status}).`;
    } catch {
      return "Telefon bildirimi gönderilemedi (ağ). Site içi bildirim yine gitti.";
    }
  }

  function pickFile(file: File | null) {
    if (!file) return;
    if (file.size > 300_000) {
      setError("Resim çok büyük (en fazla 300 KB). Daha küçük bir görsel ya da bağlantı kullan.");
      return;
    }
    const reader = new FileReader();
    reader.onload = () => setImage(String(reader.result ?? ""));
    reader.onerror = () => setError("Resim okunamadı.");
    reader.readAsDataURL(file);
  }

  async function send() {
    if (!supabase) return;
    setError(null);
    setNotice(null);
    if (!title.trim()) {
      setError("Başlık yaz.");
      return;
    }
    if (mode === "app" && !everyone && !target.trim()) {
      setError("Kullanıcı adı yaz ya da “Herkes” kutusunu işaretle.");
      return;
    }

    setBusy(true);
    const rpc =
      mode === "top"
        ? supabase.rpc("broadcast_send", {
            p_title: title.trim(),
            p_body: body.trim(),
            p_image: image.trim(),
          })
        : supabase.rpc("broadcast_app_send", {
            p_title: title.trim(),
            p_body: body.trim(),
            p_image: image.trim(),
            p_target: everyone ? null : target.trim(),
          });

    const { data, error: rpcError } = await rpc;
    setBusy(false);

    if (rpcError) {
      if (/could not find the function/i.test(rpcError.message)) {
        setError("Bildirim sistemi kurulu değil: bildirim-sistemi.sql çalıştır.");
        return;
      }
      setError(rpcError.message);
      return;
    }

    const row = (data ?? {}) as Record<string, unknown>;

    // Telefona (site kapalıyken de) bildirim gönder
    const pushError = await pushToPhone(title.trim(), body.trim(), image.trim());
    setPushInfo(pushError ?? `Telefon bildirimi gönderildi → konu: ${topic}`);

    if (mode === "app") {
      setNotice(
        row.everyone === true
          ? `Uygulama bildirimi herkese gönderildi (${String(row.sent ?? 0)} kişi) ve üst bildirim olarak da yayınlandı.`
          : "Uygulama bildirimi gönderildi ve üst bildirim olarak da yayınlandı.",
      );
    } else {
      setNotice("Üst bildirim herkese gönderildi.");
    }
    setTitle("");
    setBody("");
    setImage("");
    setTarget("");
  }

  return (
    <div className="space-y-4">
      <div className="flex gap-1.5">
        <button
          type="button"
          onClick={() => setMode("top")}
          className={
            mode === "top"
              ? "rounded-full bg-orange-500 px-3 py-1.5 text-xs font-black text-black"
              : "rounded-full bg-white/5 px-3 py-1.5 text-xs font-bold text-white/60 hover:bg-white/10"
          }
        >
          Üst bildirim
        </button>
        <button
          type="button"
          onClick={() => setMode("app")}
          className={
            mode === "app"
              ? "rounded-full bg-orange-500 px-3 py-1.5 text-xs font-black text-black"
              : "rounded-full bg-white/5 px-3 py-1.5 text-xs font-bold text-white/60 hover:bg-white/10"
          }
        >
          Uygulama bildirimi
        </button>
      </div>

      <div className="card p-4">
        <h2 className="text-sm font-bold">
          {mode === "top" ? "Üst Bildirim Gönder" : "Uygulama Bildirimi Gönder"}
        </h2>
        <p className="mt-1 text-[0.7rem] text-muted-2">
          {mode === "top"
            ? "Site üstünde şerit olarak herkese gösterilir; izin verenlerde tarayıcı bildirimi de çıkar."
            : "Seçtiğin kişiye (ya da herkese) bildirim kutusuna düşer; ayrıca üst bildirim olarak da yayınlanır."}
        </p>

        {mode === "app" ? (
          <div className="mt-3 space-y-2">
            <label className="flex items-center gap-2 rounded-xl border border-white/10 bg-black/30 px-3 py-2 text-xs font-bold text-white/80">
              <input
                type="checkbox"
                checked={everyone}
                onChange={(event) => setEveryone(event.target.checked)}
                className="h-4 w-4"
              />
              Herkes (isim yazmadan tüm kullanıcılara gönder)
            </label>
            {!everyone ? (
              <input
                className="field"
                value={target}
                onChange={(event) => setTarget(event.target.value)}
                placeholder="kullanıcı adı veya e-posta"
              />
            ) : null}
          </div>
        ) : (
          <p className="mt-3 rounded-xl border border-orange-400/30 bg-orange-500/10 px-3 py-2 text-[0.7rem] font-bold text-orange-200">
            Üst bildirim yalnızca herkese gönderilebilir.
          </p>
        )}

        <input
          className="field mt-3"
          value={title}
          onChange={(event) => setTitle(event.target.value)}
          maxLength={120}
          placeholder="Bildirim başlığı"
        />
        <textarea
          className="field mt-2 resize-none text-[0.8rem] leading-relaxed"
          value={body}
          onChange={(event) => setBody(event.target.value)}
          rows={4}
          maxLength={500}
          placeholder="Mesaj (istersen boş bırak)"
        />

        <div className="mt-2 space-y-2">
          <input
            className="field"
            value={image.startsWith("data:") ? "" : image}
            onChange={(event) => setImage(event.target.value)}
            placeholder="Resim bağlantısı (https://…) — opsiyonel"
          />
          <div className="flex items-center gap-2">
            <label className="cursor-pointer rounded-xl border border-white/15 px-3 py-2 text-xs font-bold text-white/70 hover:bg-white/10">
              Resim seç
              <input
                type="file"
                accept="image/*"
                className="hidden"
                onChange={(event) => pickFile(event.target.files?.[0] ?? null)}
              />
            </label>
            {image ? (
              <>
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img src={image} alt="" className="h-10 w-10 rounded-lg object-cover" />
                <button
                  type="button"
                  onClick={() => setImage("")}
                  className="text-xs font-bold text-red-300"
                >
                  kaldır
                </button>
              </>
            ) : (
              <span className="text-[11px] text-white/35">Resim eklenmedi</span>
            )}
          </div>
        </div>

        <div className="mt-3 rounded-xl border border-sky-400/30 bg-sky-500/10 p-3">
          <p className="text-[0.7rem] font-black text-sky-200">
            Telefona bildirim (site kapalıyken de düşer)
          </p>
          <p className="mt-1 text-[0.65rem] leading-relaxed text-sky-100/70">
            Telefona <b>ntfy</b> uygulamasını kur, aşağıdaki konuya abone ol. Bildirim gönderdiğinde
            uygulama kapalı olsa bile telefonun üstünde çıkar.
          </p>
          <div className="mt-2 flex items-center gap-2">
            <input
              className="field"
              value={topic}
              onChange={(event) => saveTopic(event.target.value)}
              placeholder="cpmsatis-bildirim"
            />
            <button
              type="button"
              onClick={() => {
                void navigator.clipboard?.writeText(topic);
                setPushInfo("Konu adı kopyalandı.");
              }}
              className="shrink-0 rounded-xl border border-white/15 px-3 py-2 text-xs font-bold text-white/70 hover:bg-white/10"
            >
              Kopyala
            </button>
          </div>
        </div>

        <button
          type="button"
          onClick={() => void send()}
          disabled={busy}
          className="btn btn-primary mt-3 h-10 w-full text-sm disabled:opacity-50"
        >
          {busy ? <Spinner /> : mode === "top" ? "🔔 Üst Bildirimi Gönder" : "📣 Uygulama Bildirimi Gönder"}
        </button>

        {pushInfo ? <p className="mt-2 text-[0.72rem] font-bold text-sky-300">{pushInfo}</p> : null}
        {notice ? <p className="mt-2 text-[0.72rem] font-bold text-emerald-300">{notice}</p> : null}
        {error ? <p className="mt-2 text-[0.72rem] font-bold text-red-300">{error}</p> : null}
      </div>
    </div>
  );
}
