"use client";

import Link from "next/link";
import { useEffect, useState, type FormEvent } from "react";
import { AuthShell } from "@/components/auth/auth-shell";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

/** E-postadaki bağlantıdan gelen kullanıcıya yeni şifre belirttir. */
export function ResetConfirmClient() {
  const supabase = getSupabaseBrowserClient();
  const [state, setState] = useState<"checking" | "ready" | "invalid" | "done">("checking");
  const [password, setPassword] = useState("");
  const [repeat, setRepeat] = useState("");
  const [show, setShow] = useState(false);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!supabase) {
      setState("invalid");
      return;
    }

    const hashError =
      typeof window !== "undefined" && window.location.hash.includes("error_description")
        ? decodeURIComponent(window.location.hash.split("error_description=")[1]?.split("&")[0] ?? "")
        : null;

    if (hashError) {
      setError(hashError);
      setState("invalid");
      return;
    }

    let attempts = 0;
    let cancelled = false;

    const check = async () => {
      const { data } = await supabase.auth.getSession();
      if (cancelled) return;
      if (data.session) {
        setState("ready");
        return;
      }
      attempts += 1;
      if (attempts > 40) {
        setState("invalid");
        return;
      }
      window.setTimeout(check, 250);
    };

    void check();
    const { data: sub } = supabase.auth.onAuthStateChange((_event, session) => {
      if (session) setState("ready");
    });

    return () => {
      cancelled = true;
      sub.subscription.unsubscribe();
    };
  }, [supabase]);

  async function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);

    if (password.length < 6) {
      setError("Şifre en az 6 karakter olmalı.");
      return;
    }
    if (password !== repeat) {
      setError("Şifreler aynı değil.");
      return;
    }
    if (!supabase) {
      setError("Bağlantı kurulamadı. Sayfayı yenileyip tekrar dene.");
      return;
    }

    setPending(true);
    const { error: updateError } = await supabase.auth.updateUser({ password });
    setPending(false);

    if (updateError) {
      setError(`Şifre güncellenemedi: ${updateError.message}`);
      return;
    }

    await supabase.auth.signOut();
    setState("done");
  }

  if (state === "checking") {
    return (
      <AuthShell
        eyebrow="Şifre yenileme"
        title="Kontrol ediliyor"
        subtitle="Bağlantın doğrulanıyor, bir saniye…"
      >
        <div className="flex items-center justify-center gap-2 py-6 text-sm text-muted">
          <Spinner /> Bağlantı doğrulanıyor…
        </div>
      </AuthShell>
    );
  }

  if (state === "invalid") {
    return (
      <AuthShell
        eyebrow="Şifre yenileme"
        title="Bağlantı geçersiz"
        subtitle="Bu bağlantının süresi dolmuş olabilir."
      >
        <div className="space-y-4">
          {error && (
            <div className="rounded-xl border border-danger/35 bg-danger/10 px-4 py-3 text-sm text-[#ffb3bb]">
              {error}
            </div>
          )}
          <p className="text-[0.82rem] leading-relaxed text-muted-2">
            Sıfırlama bağlantıları 1 saat geçerlidir ve yalnızca bir kez kullanılabilir. Yeni bir
            bağlantı isteyebilirsin.
          </p>
          <Link href="/sifre-sifirla" className="btn btn-primary h-11 w-full text-sm">
            Yeni bağlantı iste
          </Link>
          <Link href="/giris" className="block text-center text-sm text-muted hover:text-accent">
            Girişe dön
          </Link>
        </div>
      </AuthShell>
    );
  }

  if (state === "done") {
    return (
      <AuthShell
        eyebrow="Şifre yenileme"
        title="Şifren güncellendi"
        subtitle="Yeni şifrenle giriş yapabilirsin."
      >
        <div className="space-y-4">
          <div className="rounded-xl border border-accent/35 bg-accent/10 px-4 py-3 text-sm text-accent-soft">
            Şifren başarıyla değiştirildi. Güvenlik için tüm oturumlar kapatıldı.
          </div>
          <Link href="/giris" className="btn btn-primary h-11 w-full text-sm">
            Giriş yap
          </Link>
        </div>
      </AuthShell>
    );
  }

  return (
    <AuthShell
      eyebrow="Şifre yenileme"
      title="Yeni şifre belirle"
      subtitle="En az 6 karakter. Kolay tahmin edilen bir şifre seçme."
    >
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
          <label htmlFor="new-password" className="mb-1.5 block text-[0.78rem] font-semibold text-muted">
            Yeni şifre
          </label>
          <div className="relative">
            <input
              id="new-password"
              type={show ? "text" : "password"}
              autoComplete="new-password"
              className="field h-12 pr-16 text-[0.95rem]"
              placeholder="••••••••"
              value={password}
              onChange={(event) => setPassword(event.target.value)}
            />
            <button
              type="button"
              onClick={() => setShow((value) => !value)}
              className="absolute right-3 top-1/2 -translate-y-1/2 text-[0.7rem] font-semibold text-muted hover:text-accent"
            >
              {show ? "Gizle" : "Göster"}
            </button>
          </div>
        </div>

        <div>
          <label htmlFor="repeat-password" className="mb-1.5 block text-[0.78rem] font-semibold text-muted">
            Yeni şifre (tekrar)
          </label>
          <input
            id="repeat-password"
            type={show ? "text" : "password"}
            autoComplete="new-password"
            className="field h-12 text-[0.95rem]"
            placeholder="••••••••"
            value={repeat}
            onChange={(event) => setRepeat(event.target.value)}
          />
        </div>

        <button type="submit" className="btn btn-primary h-12 w-full text-[0.98rem]" disabled={pending}>
          {pending ? (
            <>
              <Spinner /> Kaydediliyor…
            </>
          ) : (
            "Şifremi güncelle"
          )}
        </button>
      </form>
    </AuthShell>
  );
}
