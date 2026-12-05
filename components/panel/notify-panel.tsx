"use client";

import { useMemo, useState } from "react";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

/** Üst bildirim — herkese, resimli. Site üstünde şerit olarak çıkar. */
export function NotifyPanel() {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [image, setImage] = useState("");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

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

    setBusy(true);
    const { data, error: rpcError } = await supabase.rpc("broadcast_send", {
      p_title: title.trim(),
      p_body: body.trim(),
      p_image: image.trim(),
    });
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
    if (row.ok === false) {
      setError(String(row.error ?? "Gönderilemedi."));
      return;
    }

    setNotice("Üst bildirim herkese gönderildi.");
    setTitle("");
    setBody("");
    setImage("");
  }

  return (
    <div className="card p-4">
      <h2 className="text-sm font-bold">Üst Bildirim Gönder</h2>
      <p className="mt-1 text-[0.7rem] text-muted-2">
        Site üstünde şerit olarak herkese gösterilir. Resim ekleyebilirsin.
      </p>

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
      <p className="mt-1 text-right text-[0.62rem] text-muted-2">{body.length}/500</p>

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

      <button
        type="button"
        onClick={() => void send()}
        disabled={busy}
        className="btn btn-primary mt-3 h-10 w-full text-sm disabled:opacity-50"
      >
        {busy ? <Spinner /> : "🔔 Üst Bildirimi Gönder"}
      </button>

      {notice ? <p className="mt-2 text-[0.72rem] font-bold text-emerald-300">{notice}</p> : null}
      {error ? <p className="mt-2 text-[0.72rem] font-bold text-red-300">{error}</p> : null}
    </div>
  );
}
