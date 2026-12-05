"use client";

import { useMemo, useState } from "react";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

/** Bildirim gönder — kişinin bildirim kutusuna düşer. */
export function NotifyPanel() {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [query, setQuery] = useState("");
  const [title, setTitle] = useState("");
  const [body, setBody] = useState("");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function findProfile(value: string) {
    if (!supabase) return null;
    const clean = value.trim().replace(/^@/, "");
    if (!clean) return null;
    const { data, error: queryError } = await supabase
      .from("profiles")
      .select("id, username, email")
      .or(`username.ilike.%${clean}%,email.ilike.${clean}`)
      .limit(1)
      .maybeSingle();
    if (queryError) return null;
    return (data as { id: string; username: string } | null) ?? null;
  }

  async function send() {
    if (!supabase) return;
    setError(null);
    setNotice(null);
    if (title.trim().length < 2) {
      setError("Bildirim başlığı yaz.");
      return;
    }

    setBusy(true);
    const profile = await findProfile(query);
    if (!profile) {
      setBusy(false);
      setError("Kullanıcı bulunamadı. Kullanıcı adı veya e-posta ile ara.");
      return;
    }

    const { error: rpcError } = await supabase.rpc("admin_notify", {
      p_user: profile.id,
      p_title: title.trim(),
      p_body: body.trim(),
      p_link: null,
      p_kind: "staff",
    });
    setBusy(false);

    if (rpcError) {
      if (/could not find the function/i.test(rpcError.message)) {
        setError("admin_notify fonksiyonu yok. panel-kurulum.sql çalıştır.");
        return;
      }
      setError(rpcError.message);
      return;
    }

    setNotice(`Bildirim gönderildi: @${profile.username}`);
    setTitle("");
    setBody("");
  }

  return (
    <div className="card p-4">
      <h2 className="text-sm font-bold">Bildirim Gönder</h2>
      <p className="mt-1 text-[0.7rem] text-muted-2">
        Kullanıcı adı veya e-posta yaz, başlık ve mesajı gir. Bildirim kişinin bildirim kutusuna düşer.
      </p>

      <input
        className="field mt-3"
        value={query}
        onChange={(event) => setQuery(event.target.value)}
        placeholder="kullanıcı adı veya e-posta"
      />
      <input
        className="field mt-2"
        value={title}
        onChange={(event) => setTitle(event.target.value)}
        maxLength={120}
        placeholder="Bildirim başlığı"
      />
      <textarea
        className="field mt-2 resize-none text-[0.8rem] leading-relaxed"
        value={body}
        onChange={(event) => setBody(event.target.value)}
        rows={5}
        maxLength={500}
        placeholder="Bildirim mesajı (istersen boş bırak)"
      />
      <p className="mt-1 text-right text-[0.62rem] text-muted-2">{body.length}/500</p>

      <button
        type="button"
        onClick={() => void send()}
        disabled={busy}
        className="btn btn-primary mt-2 h-10 w-full text-sm disabled:opacity-50"
      >
        {busy ? <Spinner /> : "🔔 Bildirim Gönder"}
      </button>

      {notice ? <p className="mt-2 text-[0.72rem] font-bold text-emerald-300">{notice}</p> : null}
      {error ? <p className="mt-2 text-[0.72rem] font-bold text-red-300">{error}</p> : null}
    </div>
  );
}
