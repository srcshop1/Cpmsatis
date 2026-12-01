"use client";

import { useEffect, useState } from "react";
import { Spinner } from "@/components/ui/spinner";
import { cooldownSeconds, registerSend } from "@/lib/otp";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

/** Hesabı silme: şifre + şifre tekrarı doğruysa hesap kalıcı olarak silinir */
export function DeleteAccountDialog({
  open,
  email,
  hasPassword = true,
  onClose,
  onDeleted,
}: {
  open: boolean;
  email: string;
  hasPassword?: boolean;
  onClose: () => void;
  onDeleted: () => void;
}) {
  const supabase = getSupabaseBrowserClient();
  const [first, setFirst] = useState("");
  const [second, setSecond] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [linkSent, setLinkSent] = useState(false);
  const [wait, setWait] = useState(0);

  useEffect(() => {
    if (open) {
      setFirst("");
      setSecond("");
      setError(null);
      setBusy(false);
      setLinkSent(false);
      setWait(0);
    }
  }, [open]);

  useEffect(() => {
    if (wait <= 0) return;
    const timer = window.setInterval(() => {
      setWait((value) => (value <= 1 ? 0 : value - 1));
    }, 1000);
    return () => window.clearInterval(timer);
  }, [wait]);

  if (!open) return null;

  /** Google ile açılmış hesap: doğrulama için Google'a gönderir. */
  async function verifyWithGoogle() {
    if (!supabase) return;
    setBusy(true);
    setError(null);
    const base = process.env.NEXT_PUBLIC_BASE_PATH || "";
    const { error: oauthError } = await supabase.auth.signInWithOAuth({
      provider: "google",
      options: {
        redirectTo: `${window.location.origin}${base}/hesap-sil/`,
        queryParams: { prompt: "select_account" },
      },
    });
    if (oauthError) {
      setBusy(false);
      setError(`Google bağlantısı açılamadı: ${oauthError.message}`);
    }
  }

  async function handleDelete() {
    if (busy) return;
    setError(null);

    if (!first) {
      setError("Şifreni yazman gerekiyor.");
      return;
    }
    if (first !== second) {
      setError("İki şifre aynı değil.");
      return;
    }
    if (!supabase) {
      setError("Bağlantı kurulamadı, sayfayı yenile.");
      return;
    }

    setBusy(true);
    const check = await supabase.auth.signInWithPassword({ email, password: first });
    if (check.error) {
      setBusy(false);
      setError("Şifre yanlış.");
      return;
    }

    // Şifre doğru: hesap silme bağlantısı gönder
    const waitSeconds = cooldownSeconds("delete", email);
    if (waitSeconds > 0) {
      setBusy(false);
      setWait(waitSeconds);
      setError(
        `Çok sık deneme. ${waitSeconds < 60 ? `${waitSeconds} saniye` : `${Math.ceil(waitSeconds / 60)} dakika`} sonra tekrar dene.`,
      );
      return;
    }

    const base = process.env.NEXT_PUBLIC_BASE_PATH || "";
    const { error: linkError } = await supabase.auth.signInWithOtp({
      email,
      options: {
        shouldCreateUser: false,
        emailRedirectTo: `${window.location.origin}${base}/hesap-sil/`,
      },
    });

    setBusy(false);

    if (linkError) {
      setError(
        /rate limit|too many/i.test(linkError.message)
          ? "Çok fazla bağlantı istendi. Bir süre bekleyip tekrar dene."
          : `Bağlantı gönderilemedi: ${linkError.message}`,
      );
      return;
    }

    const lock = registerSend("delete", email);
    setWait(lock > 0 ? lock : cooldownSeconds("delete", email));
    setLinkSent(true);
  }

  return (
    <div className="fixed inset-0 z-[100] flex items-center justify-center px-4">
      <button
        type="button"
        className="absolute inset-0 bg-black/70 backdrop-blur-sm"
        onClick={onClose}
        aria-label="Kapat"
      />

      <div className="animate-pop relative w-full max-w-sm rounded-2xl border border-danger/30 bg-surface p-5">
        <h2 className="text-base font-bold">Hesabı sil</h2>
        <p className="mt-1 text-[0.72rem] leading-relaxed text-muted-2">
          Onaylarsan hesabınla birlikte ilanların, mesajların ve değerlendirmelerin silinir. Bu işlem
          geri alınamaz.
        </p>

        {hasPassword ? (
          <>
            <label className="mt-3 block text-[0.7rem] font-semibold text-muted">Şifren</label>
        <input
          className="field mt-1 h-10 text-[0.8rem]"
          type="password"
          autoComplete="current-password"
          value={first}
          onChange={(event) => setFirst(event.target.value)}
          placeholder="Şifreni yaz"
        />

        <label className="mt-2 block text-[0.7rem] font-semibold text-muted">Şifreni tekrar yaz</label>
        <input
          className="field mt-1 h-10 text-[0.8rem]"
          type="password"
          autoComplete="current-password"
          value={second}
          onChange={(event) => setSecond(event.target.value)}
          placeholder="Şifreni bir daha yaz"
        />

          </>
        ) : (
          <div className="mt-3 rounded-xl border border-line bg-white/4 px-3 py-2.5">
            <p className="text-[0.72rem] leading-relaxed text-muted">
              Bu hesap <b className="text-text">Google ile</b> açıldı, şifresi yok. Onay için Google
              hesabınla giriş yapman yeterli.
            </p>
          </div>
        )}

        {error && <p className="mt-2 text-[0.7rem] text-[#ffb3bb]">{error}</p>}

        {linkSent ? (
          <div className="mt-3 rounded-xl border border-accent/30 bg-accent/8 p-3">
            <p className="text-[0.75rem] leading-relaxed text-accent-soft">
              <b>Bağlantı gönderildi.</b>{" "}
              <span className="text-muted">
                {email} adresine hesabını silmen için ayrı bir bağlantı yolladık. Gelen kutunu ve
                spam klasörünü kontrol et. Bağlantıya tıklayınca son onay ekranı açılır.
              </span>
            </p>
            <button
              type="button"
              onClick={() => void handleDelete()}
              disabled={busy || wait > 0}
              className="mt-2 text-[0.7rem] text-accent disabled:text-muted-2"
            >
              {busy
                ? "Gönderiliyor…"
                : wait > 0
                  ? `Tekrar gönder: ${wait < 60 ? `${wait} sn` : `${Math.ceil(wait / 60)} dk`}`
                  : "Bağlantıyı tekrar gönder"}
            </button>
          </div>
        ) : (
          <div className="mt-4 flex gap-2">
            <button
              type="button"
              onClick={onClose}
              disabled={busy}
              className="btn btn-ghost h-10 flex-1 text-sm"
            >
              Vazgeç
            </button>
            <button
              type="button"
              onClick={hasPassword ? handleDelete : verifyWithGoogle}
              disabled={busy || (!hasPassword ? false : wait > 0)}
              className="btn h-10 flex-1 bg-danger/90 text-sm font-semibold text-white transition hover:bg-danger disabled:opacity-60"
            >
              {busy ? (
                <Spinner />
              ) : !hasPassword ? (
                "Google ile doğrula"
              ) : wait > 0 ? (
                `${Math.ceil(wait / 60)} dk`
              ) : (
                "Bağlantı gönder"
              )}
            </button>
          </div>
        )}

        <p className="mt-2 text-[0.68rem] leading-relaxed text-muted-2">
          Bağlantıdaki son onay ekranında hesabın <b>kalıcı olarak</b> silinir. Bu işlem geri
          alınamaz.
        </p>
      </div>
    </div>
  );
}
