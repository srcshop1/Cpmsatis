"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { useAuth } from "@/components/auth/auth-provider";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

/**
 * Hesap silme bağlantısına tıklayan kullanıcı için son onay ekranı.
 * Bağlantı, kullanıcıyı oturum açmış hâlde bu sayfaya getirir.
 */
export function DeleteAccountConfirmClient() {
  const router = useRouter();
  const supabase = getSupabaseBrowserClient();
  const { user, loading, signOut, refreshUser } = useAuth();
  const [state, setState] = useState<"checking" | "ready" | "invalid" | "deleting" | "done">(
    "checking",
  );
  const [error, setError] = useState<string | null>(null);
  const [confirmText, setConfirmText] = useState("");

  useEffect(() => {
    if (loading) return;

    if (user) {
      setState("ready");
      return;
    }

    if (!supabase) {
      setState("invalid");
      return;
    }

    let attempts = 0;
    let cancelled = false;

    const check = async () => {
      const { data } = await supabase.auth.getSession();
      if (cancelled) return;
      if (data.session) {
        await refreshUser();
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
    return () => {
      cancelled = true;
    };
  }, [loading, user, supabase, refreshUser]);

  async function deleteAccount() {
    if (!supabase) return;
    if (confirmText.trim().toUpperCase() !== "SİL") {
      setError("Onaylamak için kutuya SİL yaz.");
      return;
    }

    setState("deleting");
    setError(null);

    const { error: deleteError } = await supabase.rpc("delete_my_account");

    if (deleteError) {
      setState("ready");
      setError(
        /could not find the function|schema cache/i.test(deleteError.message)
          ? "Hesap silme şu an kapalı. Birazdan tekrar dene ya da destekten yaz."
          : `Hesap silinemedi: ${deleteError.message}`,
      );
      return;
    }

    await signOut();
    setState("done");
    setTimeout(() => router.replace("/"), 1800);
  }

  if (state === "checking") {
    return (
      <main className="mx-auto flex min-h-screen max-w-md flex-col items-center justify-center gap-3 px-5 text-center">
        <Spinner />
        <p className="text-sm text-muted">Bağlantın doğrulanıyor…</p>
      </main>
    );
  }

  if (state === "invalid") {
    return (
      <main className="mx-auto flex min-h-screen max-w-md flex-col items-center justify-center px-5">
        <div className="card w-full p-6 text-center">
          <h1 className="text-base font-bold">Bağlantı geçersiz</h1>
          <p className="mt-2 text-[0.8rem] leading-relaxed text-muted-2">
            Bu bağlantının süresi dolmuş ya da daha önce kullanılmış. Profil sayfasından yeni bir
            silme bağlantısı isteyebilirsin.
          </p>
          <Link href="/profil" className="btn btn-primary mt-4 h-10 w-full text-sm">
            Profile dön
          </Link>
        </div>
      </main>
    );
  }

  if (state === "done") {
    return (
      <main className="mx-auto flex min-h-screen max-w-md flex-col items-center justify-center px-5">
        <div className="card w-full p-6 text-center">
          <h1 className="text-base font-bold">Hesabın silindi</h1>
          <p className="mt-2 text-[0.8rem] leading-relaxed text-muted-2">
            İlanların, mesajların ve değerlendirmelerin de silindi. Ana sayfaya yönlendiriliyorsun.
          </p>
        </div>
      </main>
    );
  }

  return (
    <main className="mx-auto flex min-h-screen max-w-md flex-col items-center justify-center px-5">
      <div className="card w-full p-6">
        <h1 className="text-base font-bold text-[#ffc9cf]">Hesabını sil</h1>
        <p className="mt-2 text-[0.8rem] leading-relaxed text-muted-2">
          {user ? `@${user.username}` : "Hesabın"} kalıcı olarak silinecek. İlanların, mesajların,
          değerlendirmelerin ve rozetlerin de gider. <b className="text-muted">Bu işlem geri alınamaz.</b>
        </p>

        <label htmlFor="confirm-delete" className="mt-4 block text-[0.75rem] font-semibold text-muted">
          Onaylamak için <b>SİL</b> yaz
        </label>
        <input
          id="confirm-delete"
          className="field mt-1.5 h-11 text-[0.9rem]"
          value={confirmText}
          onChange={(event) => setConfirmText(event.target.value)}
          placeholder="SİL"
          autoCapitalize="characters"
        />

        {error && <p className="mt-2 text-[0.72rem] text-[#ffb3bb]">{error}</p>}

        <button
          type="button"
          onClick={() => void deleteAccount()}
          disabled={state === "deleting"}
          className="btn mt-4 h-11 w-full bg-danger/90 text-sm font-semibold text-white hover:bg-danger disabled:opacity-60"
        >
          {state === "deleting" ? <Spinner /> : "Hesabımı kalıcı olarak sil"}
        </button>

        <Link href="/profil" className="btn btn-ghost mt-2 h-11 w-full text-sm">
          Vazgeç
        </Link>
      </div>
    </main>
  );
}
