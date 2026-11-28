"use client";

import Link from "next/link";
import { useState, type FormEvent } from "react";
import { AuthShell } from "@/components/auth/auth-shell";
import { Spinner } from "@/components/ui/spinner";
import { cooldownSeconds, registerSend } from "@/lib/otp";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

const BASE = process.env.NEXT_PUBLIC_BASE_PATH || "";

/** E-posta gir → Supabase sıfırlama bağlantısı gönderir. */
export function ResetRequestClient() {
  const supabase = getSupabaseBrowserClient();
  const [email, setEmail] = useState("");
  const [pending, setPending] = useState(false);
  const [sent, setSent] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);

    const value = email.trim().toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value)) {
      setError("Geçerli bir e-posta adresi gir.");
      return;
    }
    if (!supabase) {
      setError("Bağlantı kurulamadı. Sayfayı yenileyip tekrar dene.");
      return;
    }

    // Spam koruması: çok sık istek → bekleme
    const waitSeconds = cooldownSeconds("reset", value);
    if (waitSeconds > 0) {
      setError(
        waitSeconds < 60
          ? `Çok sık deneme. ${waitSeconds} saniye sonra tekrar dene.`
          : `Çok sık deneme. ${Math.ceil(waitSeconds / 60)} dakika sonra tekrar dene.`,
      );
      return;
    }

    setPending(true);
    const { error: resetError } = await supabase.auth.resetPasswordForEmail(value, {
      redirectTo: `${window.location.origin}${BASE}/sifre-yenile/`,
    });
    setPending(false);

    if (resetError) {
      if (/rate limit|too many/i.test(resetError.message)) {
        setError("Çok fazla deneme yapıldı. Birkaç dakika sonra tekrar dene.");
      } else {
        setError(`Bağlantı gönderilemedi: ${resetError.message}`);
      }
      return;
    }

    const lock = registerSend("reset", value);
    if (lock > 0) {
      setError(
        `Çok fazla deneme yaptın. ${Math.ceil(lock / 60)} dakika boyunca yeni bağlantı istenemez.`,
      );
    }

    setSent(true);
  }

  return (
    <AuthShell
      eyebrow="Şifre sıfırlama"
      title="Şifremi unuttum"
      subtitle="Hesabının e-posta adresini gir, sıfırlama bağlantısı gönderelim."
    >
      {sent ? (
        <div className="space-y-4">
          <div className="rounded-xl border border-accent/35 bg-accent/10 px-4 py-3 text-sm leading-relaxed text-accent-soft">
            <strong className="block text-[#d8f5ea]">Bağlantı gönderildi.</strong>
            <span className="text-muted">
              {email} adresine bir bağlantı yolladık. Gelen kutunu ve <b>spam</b> klasörünü
              kontrol et. Bağlantı 1 saat geçerli.
            </span>
          </div>

          <p className="text-[0.78rem] leading-relaxed text-muted-2">
            E-posta gelmediyse adresi yanlış yazmış olabilirsin; aynı bilgiyi kullanan başka bir
            hesap da olabilir. Birkaç dakika sonra yeniden deneyebilirsin.
          </p>

          <button
            type="button"
            onClick={() => {
              setSent(false);
              setEmail("");
              setError(null);
            }}
            className="btn btn-ghost h-11 w-full text-sm"
          >
            Başka e-posta dene
          </button>

          <Link href="/giris" className="block text-center text-sm font-semibold text-accent">
            Girişe dön
          </Link>
        </div>
      ) : (
        <form onSubmit={onSubmit} className="space-y-4" noValidate>
          {error && (
            <div
              role="alert"
              className="rounded-xl border border-danger/35 bg-danger/10 px-4 py-3 text-sm text-[#ffb3bb]"
            >
              {error}
            </div>
          )}

          <div>
            <label htmlFor="reset-email" className="mb-1.5 block text-[0.78rem] font-semibold text-muted">
              E-posta adresi
            </label>
            <input
              id="reset-email"
              type="email"
              inputMode="email"
              autoComplete="email"
              autoCapitalize="none"
              spellCheck={false}
              className="field h-12 text-[0.95rem]"
              placeholder="ornek@mail.com"
              value={email}
              onChange={(event) => setEmail(event.target.value)}
            />
          </div>

          <button
            type="submit"
            className="btn btn-primary h-12 w-full text-[0.98rem]"
            disabled={pending}
          >
            {pending ? (
              <>
                <Spinner /> Gönderiliyor…
              </>
            ) : (
              "Sıfırlama bağlantısı gönder"
            )}
          </button>

          <p className="text-center text-sm text-muted">
            <Link href="/giris" className="font-semibold text-accent hover:text-accent-soft">
              Girişe dön
            </Link>
          </p>
        </form>
      )}
    </AuthShell>
  );
}
