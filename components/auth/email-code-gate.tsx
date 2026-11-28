"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { cooldownSeconds, registerSend, type OtpPurpose } from "@/lib/otp";

function formatWait(seconds: number) {
  if (seconds < 60) return `${seconds} saniye`;
  const minutes = Math.ceil(seconds / 60);
  if (minutes < 60) return `${minutes} dakika`;
  return `${Math.ceil(minutes / 60)} saat`;
}

/**
 * E-posta ile 6 haneli kod doğrulama adımı.
 * Kod doğrulanınca onVerified() çağrılır (şifre değiştirme / hesap silme).
 */
export function EmailCodeGate({
  email,
  purpose,
  title,
  onVerified,
  onCancel,
  busy = false,
}: {
  email: string;
  purpose: OtpPurpose;
  title: string;
  onVerified: () => void | Promise<void>;
  onCancel?: () => void;
  busy?: boolean;
}) {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [code, setCode] = useState("");
  const [sending, setSending] = useState(false);
  const [sent, setSent] = useState(false);
  const [verifying, setVerifying] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [wait, setWait] = useState(0);
  const autoSent = useRef(false);

  const sendCode = useCallback(async () => {
    if (!supabase) {
      setError("Bağlantı kurulamadı, sayfayı yenile.");
      return;
    }

    const remaining = cooldownSeconds(purpose, email);
    if (remaining > 0) {
      setWait(remaining);
      setError(`Çok sık deneme. ${formatWait(remaining)} sonra tekrar dene.`);
      return;
    }

    setSending(true);
    setError(null);

    const { error: sendError } = await supabase.auth.signInWithOtp({
      email,
      options: { shouldCreateUser: false },
    });

    setSending(false);

    if (sendError) {
      if (/rate limit|too many/i.test(sendError.message)) {
        setError("Çok fazla kod istendi. Bir süre bekleyip tekrar dene.");
      } else {
        setError(`Kod gönderilemedi: ${sendError.message}`);
      }
      return;
    }

    const lock = registerSend(purpose, email);
    setSent(true);
    setWait(lock > 0 ? lock : cooldownSeconds(purpose, email));
    if (lock > 0) {
      setError(`Çok fazla deneme yaptın. ${formatWait(lock)} boyunca yeni kod istenemez.`);
    }
  }, [email, purpose, supabase]);

  // Ekran açılınca kodu bir kez otomatik gönder
  useEffect(() => {
    if (autoSent.current) return;
    autoSent.current = true;
    void sendCode();
  }, [sendCode]);

  // Geri sayım
  useEffect(() => {
    if (wait <= 0) return;
    const timer = window.setInterval(() => {
      setWait((value) => (value <= 1 ? 0 : value - 1));
    }, 1000);
    return () => window.clearInterval(timer);
  }, [wait]);

  async function verify() {
    if (!supabase) return;
    const token = code.replace(/\D/g, "");
    if (token.length !== 6) {
      setError("Kodu 6 haneli olarak gir.");
      return;
    }

    setVerifying(true);
    setError(null);

    const { error: verifyError } = await supabase.auth.verifyOtp({
      email,
      token,
      type: "email",
    });

    if (verifyError) {
      setVerifying(false);
      setError(
        /expired|invalid/i.test(verifyError.message)
          ? "Kod yanlış veya süresi dolmuş. Yeni kod isteyebilirsin."
          : `Kod doğrulanamadı: ${verifyError.message}`,
      );
      return;
    }

    await onVerified();
    setVerifying(false);
  }

  return (
    <div className="mt-3 rounded-xl border border-line bg-white/3 p-3.5">
      <p className="text-[0.78rem] font-semibold text-text">{title}</p>
      <p className="mt-1 text-[0.72rem] leading-relaxed text-muted-2">
        <b className="text-muted">{email}</b> adresine 6 haneli kod gönderdik. Kod 10 dakika
        geçerli. Gelmediyse spam klasörüne bak.
      </p>

      {error && <p className="mt-2 text-[0.72rem] text-[#ffb3bb]">{error}</p>}

      <div className="mt-2.5 flex items-center gap-2">
        <input
          className="field h-11 flex-1 text-center text-[1.05rem] font-bold tracking-[0.35em]"
          inputMode="numeric"
          autoComplete="one-time-code"
          maxLength={6}
          placeholder="000000"
          value={code}
          onChange={(event) => setCode(event.target.value.replace(/\D/g, "").slice(0, 6))}
          aria-label="E-posta doğrulama kodu"
        />
        <button
          type="button"
          onClick={() => void verify()}
          disabled={verifying || busy || code.length !== 6}
          className="btn btn-primary h-11 shrink-0 px-4 text-[0.82rem]"
        >
          {verifying ? <Spinner /> : "Doğrula"}
        </button>
      </div>

      <div className="mt-2 flex items-center justify-between text-[0.68rem]">
        <button
          type="button"
          onClick={() => void sendCode()}
          disabled={sending || wait > 0}
          className="text-accent disabled:text-muted-2"
        >
          {sending
            ? "Gönderiliyor…"
            : wait > 0
              ? `Tekrar kod: ${formatWait(wait)}`
              : sent
                ? "Kodu tekrar gönder"
                : "Kod gönder"}
        </button>
        {onCancel && (
          <button type="button" onClick={onCancel} className="text-muted-2 hover:text-muted">
            Vazgeç
          </button>
        )}
      </div>
    </div>
  );
}
