"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { EMPTY_DRAFT, mergeDraft, toNumber, type FbtbDraft } from "@/lib/fbtb";

type MenuState = {
  is_open: boolean;
  members: number;
  pending: number;
  follows: number;
  messages: number;
};

type UserHit = { id: string; username: string; avatar_url: string | null };
type ListingHit = { id: string; title: string; price: number | string; username: string };

function num(value: unknown) {
  const n = Number(value ?? 0);
  return Number.isFinite(n) ? n : 0;
}

export function FbtbMenu() {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [state, setState] = useState<MenuState | null>(null);
  const [draft, setDraft] = useState<FbtbDraft>(EMPTY_DRAFT);
  const [notice, setNotice] = useState<string | null>(null);
  const [deleteProgress, setDeleteProgress] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [members, setMembers] = useState<{ id: string; username: string }[]>([]);
  const [selected, setSelected] = useState<string[]>([]);
  const [userHits, setUserHits] = useState<UserHit[]>([]);
  const [listingQuery, setListingQuery] = useState("");
  const [listingHits, setListingHits] = useState<ListingHit[]>([]);
  const saveTimer = useRef<number | null>(null);
  const tickBusy = useRef(false);

  /** Sekme arka planda kalınca token düşer: RPC öncesi oturumu tazele. */
  const ensureSession = useCallback(async () => {
    if (!supabase) return false;
    const { data } = await supabase.auth.getSession();
    const expiresAt = (data.session?.expires_at ?? 0) * 1000;
    if (!data.session || expiresAt - Date.now() < 120_000) {
      const { error: refreshError } = await supabase.auth.refreshSession();
      if (refreshError) return false;
    }
    return true;
  }, [supabase]);

  const load = useCallback(async () => {
    if (!supabase) return;
    let result = await supabase.rpc("fbtb_menu_get");
    if (result.error && /failed to fetch|network|load failed/i.test(result.error.message)) {
      await new Promise((resolve) => window.setTimeout(resolve, 800));
      await ensureSession();
      result = await supabase.rpc("fbtb_menu_get");
    }
    const { data, error: rpcError } = result;
    if (rpcError) {
      if (/failed to fetch|network|load failed/i.test(rpcError.message)) return;
      setError(rpcError.message);
      return;
    }
    const row = (data ?? {}) as Record<string, unknown>;
    setState({
      is_open: Boolean(row.is_open),
      members: num(row.members),
      pending: num(row.pending),
      follows: num(row.follows),
      messages: num(row.messages),
    });
    setDraft(mergeDraft(row.draft));
  }, [supabase]);

  const loadMembers = useCallback(async () => {
    if (!supabase) return;
    await ensureSession();
    const { data, error: listError } = await supabase.rpc("fbtb_list_members", { p_limit: 300 });
    if (listError) {
      await supabase.auth.refreshSession();
      const retry = await supabase.rpc("fbtb_list_members", { p_limit: 300 });
      if (retry.error) return;
      const retryRows = ((retry.data ?? []) as { id: string; username: string }[]) ?? [];
      setMembers(retryRows.map((row) => ({ id: row.id, username: row.username })));
      setSelected((prev) => prev.filter((id) => retryRows.some((row) => row.id === id)));
      return;
    }
    const rows = ((data ?? []) as { id: string; username: string }[]) ?? [];
    setMembers(rows.map((row) => ({ id: row.id, username: row.username })));
    setSelected((prev) => prev.filter((id) => rows.some((row) => row.id === id)));
  }, [supabase]);

  useEffect(() => {
    void load();
    void loadMembers();
  }, [load, loadMembers]);

  useEffect(() => {
    if (typeof document === "undefined") return;
    const onVisible = () => {
      if (document.visibilityState !== "visible") return;
      void (async () => {
        await ensureSession();
        void load();
        void loadMembers();
      })();
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => document.removeEventListener("visibilitychange", onVisible);
  }, [ensureSession, load, loadMembers]);

  function update(patch: Partial<FbtbDraft>) {
    const next = { ...draft, ...patch };
    setDraft(next);
    if (saveTimer.current) window.clearTimeout(saveTimer.current);
    saveTimer.current = window.setTimeout(() => {
      if (!supabase) return;
      void supabase.rpc("fbtb_menu_save", { p_patch: next });
    }, 350);
  }

  async function close() {
    setNotice(null);
    setError(null);
    if (!supabase) return;
    await supabase.rpc("fbtb_menu_close");
    setState((prev) => (prev ? { ...prev, is_open: false } : prev));
  }

  async function reopen() {
    if (!supabase) return;
    await supabase.rpc("fbtb_menu_save", { p_patch: {} });
    setState((prev) => (prev ? { ...prev, is_open: true } : prev));
  }

  useEffect(() => {
    if (!supabase) return;
    const pending = state?.pending ?? 0;
    if (pending <= 0) return;

    let stopped = false;
    let rounds = 0;
    const pause = (ms: number) => new Promise<void>((resolve) => window.setTimeout(resolve, ms));

    const run = async () => {
      while (!stopped) {
        if (tickBusy.current) {
          await pause(50);
          continue;
        }
        tickBusy.current = true;
        await ensureSession();
        const { data, error: tickError } = await supabase.rpc("fbtb_tick");
        tickBusy.current = false;
        if (stopped) return;

        const made = typeof data === "number" ? data : 0;
        rounds += 1;

        if (rounds % 3 === 0) {
          void load();
          void loadMembers();
        }

        if (tickError) {
          await supabase.auth.refreshSession();
        }

        if (tickError || made === 0) {
          // kuyruk bitti ya da başka bir cihaz üretiyor: kısa bekle, sonra tekrar dene
          await pause(1000);
          void load();
        }
      }
    };

    void run();
    return () => {
      stopped = true;
    };
  }, [supabase, state?.pending, load, loadMembers]);

  async function createMembers() {
    if (!supabase) return;
    setNotice(null);
    setError(null);
    const count = toNumber(draft.count, 0);
    if (count < 1) return setError("Kaç üye oluşturulacağını yaz.");
    setBusy("create");

    // ---- Hızlı yol: set-bazlı toplu üretim (tek çağrıda 10.000) ----
    if (count >= 2000) {
      const step = 10000;
      let made = 0;
      let total = 0;
      let fastFailed = false;

      for (let round = 0; round < 200 && made < count; round += 1) {
        await ensureSession();
        const want = Math.min(step, count - made);
        const { data, error: bulkError } = await supabase.rpc("fbtb_bulk_make", { p_count: want });

        if (bulkError) {
          if (/could not find the function|does not exist/i.test(bulkError.message)) {
            fastFailed = true;
            break;
          }
          if (/failed to fetch|network|load failed|statement timeout/i.test(bulkError.message)) {
            await supabase.auth.refreshSession();
            await new Promise<void>((resolve) => window.setTimeout(resolve, 600));
            continue;
          }
          setBusy(null);
          return setError("Toplu üretim başarısız. SQL'i (hız modu) çalıştırdın mı?");
        }

        const row = (data ?? {}) as Record<string, unknown>;
        const created = num(row.created);
        made += created;
        total = num(row.total);
        setNotice(`Üretiliyor… ${made} / ${count} (toplam ${total})`);
        if (created === 0) break;
      }

      if (!fastFailed) {
        setBusy(null);
        void load();
        void loadMembers();
        setNotice(`${made} üye üretildi (hızlı mod). Toplam sahte üye: ${total}`);
        return;
      }
      setNotice("Hızlı mod yok — klasik yönteme geçildi.");
    }

    // Ağ hatasında sessizce tekrar dene (mobil bağlantı uzun istekte düşebiliyor)
    let result: { data: unknown; error: { message: string } | null } | null = null;
    for (let attempt = 0; attempt < 3; attempt += 1) {
      await ensureSession();
      result = await supabase.rpc("fbtb_create_members", {
        p_count: count,
        p_name: draft.name.trim(),
        p_visible: draft.visible === "1",
      });
      if (!result.error) break;
      if (!/failed to fetch|network|load failed|statement timeout/i.test(result.error.message)) break;
      await new Promise<void>((resolve) => window.setTimeout(resolve, 1200));
    }

    setBusy(null);

    const rpcError = result?.error ?? null;
    if (rpcError) {
      if (/failed to fetch|network|load failed/i.test(rpcError.message)) {
        return setError(
          "Bağlantı koptu. Birkaç kez denendi; sayfayı yenileyip tekrar dene. Üretim sunucuda kaldığı yerden devam eder.",
        );
      }
      if (/statement timeout/i.test(rpcError.message)) {
        return setError(
          "Üretim çok uzun sürdü ve kesildi. Kalanlar arka planda devam eder; menüyü açık tut.",
        );
      }
      return setError(rpcError.message);
    }

    const row = ((result?.data ?? {}) as Record<string, unknown>) ?? {};
    const queued = num(row.queued);
    setNotice(
      queued > 0
        ? `${num(row.created)} üye oluşturuldu. Kalan ${queued} üye arka planda oluşturuluyor (menü açıkken otomatik devam eder).`
        : `${num(row.created)} üye oluşturuldu.`,
    );
    setSelected([]);
    void load();
    void loadMembers();
  }

  function toggleSelect(id: string) {
    setSelected((prev) => (prev.includes(id) ? prev.filter((item) => item !== id) : [...prev, id]));
  }

  async function deleteMembers(ids: string[]) {
    if (!supabase || ids.length === 0) return;
    setNotice(null);
    setError(null);
    setBusy("delete");
    setDeleteProgress(`${ids.length} üye siliniyor…`);
    const { data, error: rpcError } = await supabase.rpc("fbtb_delete_members", { p_ids: ids });
    setBusy(null);
    if (rpcError) {
      if (/statement timeout/i.test(rpcError.message)) {
        return setError("Silme uzun sürdü ve kesildi. Daha az üye seçip tekrar dene.");
      }
      return setError(rpcError.message);
    }
    const row = (data ?? {}) as Record<string, unknown>;
    if (row.error === "empty") return setError("Silinecek üye seçilmedi.");
    setNotice(`${num(row.deleted)} üye silindi. Kalan: ${num(row.remaining)}`);
    setDeleteProgress(`${num(row.deleted)} silindi · ${num(row.remaining)} kaldı`);
    setSelected([]);
    void load();
    void loadMembers();
  }

  async function deleteAll() {
    if (!supabase) return;
    if (!window.confirm("Oluşturulan TÜM üyeler silinsin mi? Bu işlem geri alınamaz.")) return;
    setNotice(null);
    setError(null);
    setBusy("deleteAll");

    void supabase.rpc("fbtb_stop_production");

    const pause = (ms: number) => new Promise<void>((resolve) => window.setTimeout(resolve, ms));
    await ensureSession();

    let done = 0;
    let remaining = -1;
    let fails = 0;

    for (let i = 0; i < 400; i += 1) {
      const { data, error: rpcError } = await supabase.rpc("fbtb_delete_fake", {
        p_chunk: 2000,
        p_budget_ms: 15000,
      });

      if (rpcError) {
        if (/could not find the function|schema cache|PGRST202/i.test(rpcError.message)) {
          // Sunucuda yeni fonksiyon yok: eski yönteme düş
          setBusy(null);
          await deleteAllLegacy();
          return;
        }

        fails += 1;
        if (fails > 8) {
          setBusy(null);
          return setError(
            "Bağlantı sürekli kopuyor. Sayfayı yenileyip tekrar bas — kaldığı yerden devam eder.",
          );
        }
        setNotice(`${done} üye silindi… bağlantı yeniden deneniyor (${fails}/8)`);
        setDeleteProgress(`${done} silindi · bağlantı yeniden deneniyor (${fails}/8)`);
        await pause(1500);
        await ensureSession();
        continue;
      }

      fails = 0;
      const row = (data ?? {}) as Record<string, unknown>;
      done += num(row.deleted);
      remaining = num(row.remaining);
      setNotice(`${done} üye silindi… kalan ${Math.max(remaining, 0)}`);
      setDeleteProgress(`${done} silindi · ${Math.max(remaining, 0)} kaldı`);
      if (remaining <= 0) break;
    }

    setBusy(null);
    setNotice(`${done} üye silindi. Kalan: ${Math.max(remaining, 0)}`);
    setDeleteProgress(`Bitti · ${done} silindi · ${Math.max(remaining, 0)} kaldı`);
    setSelected([]);
    void load();
    void loadMembers();
  }

  async function deleteAllLegacy() {
    if (!supabase) return;
    if (!window.confirm("Oluşturulan TÜM üyeler silinsin mi? Bu işlem geri alınamaz.")) return;
    setNotice(null);
    setError(null);
    setBusy("deleteAll");

    void supabase.rpc("fbtb_stop_production");

    const pause = (ms: number) => new Promise<void>((resolve) => window.setTimeout(resolve, ms));
    const PARALLEL = 4;
    const CHUNK = 5000;
    const SLOW_CHUNK = 250;

    let done = 0;
    let remaining: number | null = null;
    let fails = 0;
    let fast = true;
    setDeleteProgress("Siliniyor… (yedek yöntem)");

    // ---- Hızlı yol: 8 paralel çağrı x 2.000 üye ----
    for (let round = 0; round < 400; round += 1) {
      await ensureSession();
      const results = await Promise.all(
        Array.from({ length: PARALLEL }, () =>
          supabase.rpc("fbtb_delete_fake", { p_chunk: CHUNK, p_budget_ms: 6000 }),
        ),
      );

      const firstError = results.find((item) => item.error)?.error;
      if (firstError) {
        if (round === 0) {
          fast = false;
          break;
        }
        await supabase.auth.refreshSession();
        fails += 1;
        if (fails > 6) {
          setBusy(null);
          return setError(
            "Silme sürekli kesiliyor. Sayfayı yenileyip tekrar bas — kaldığı yerden devam eder.",
          );
        }
        await pause(500);
        continue;
      }

      fails = 0;
      let roundDeleted = 0;
      for (const item of results) {
        const row = (item.data ?? {}) as Record<string, unknown>;
        roundDeleted += num(row.deleted);
        remaining = num(row.remaining);
      }
      done += roundDeleted;
      setNotice(`${done} üye silindi… kalan ${Math.max(remaining ?? 0, 0)}`);

      if ((remaining ?? 0) <= 0) break;
      if (roundDeleted === 0) {
        fails += 1;
        if (fails > 6) break;
        await pause(500);
      }
    }

    // ---- Yedek yol: listele + parça parça sil ----
    if (!fast) {
      let slowFails = 0;
      for (let round = 0; round < 3000; round += 1) {
        await ensureSession();
        const { data: listData, error: listError } = await supabase.rpc("fbtb_list_members", {
          p_limit: 1000,
        });
        if (listError) {
          await supabase.auth.refreshSession();
          slowFails += 1;
          if (slowFails > 5) {
            setBusy(null);
            return setError("Üye listesi alınamadı. Sayfayı yenileyip tekrar dene.");
          }
          await pause(600);
          continue;
        }

        const ids = ((listData ?? []) as { id: string }[]).map((row) => row.id);
        if (ids.length === 0) {
          remaining = 0;
          break;
        }

        const batches: string[][] = [];
        for (let i = 0; i < ids.length; i += SLOW_CHUNK) batches.push(ids.slice(i, i + SLOW_CHUNK));

        const results = await Promise.all(
          batches.map((batch) => supabase.rpc("fbtb_delete_members", { p_ids: batch })),
        );

        if (results.some((item) => item.error)) {
          slowFails += 1;
          if (slowFails > 5) {
            setBusy(null);
            return setError(
              "Silme sürekli kesiliyor. Sayfayı yenileyip tekrar bas — kaldığı yerden devam eder.",
            );
          }
          await pause(600);
          continue;
        }

        slowFails = 0;
        for (const item of results) {
          const row = (item.data ?? {}) as Record<string, unknown>;
          done += num(row.deleted);
          remaining = num(row.remaining);
        }
        setNotice(`${done} üye silindi… kalan ${Math.max(remaining ?? 0, 0)}`);
        setDeleteProgress(`${done} silindi · ${Math.max(remaining ?? 0, 0)} kaldı`);
        if ((remaining ?? 0) <= 0) break;
      }
    }

    setBusy(null);
    setNotice(`${done} üye silindi. Kalan: ${Math.max(remaining ?? 0, 0)}`);
    setDeleteProgress(`Bitti · ${done} silindi · ${Math.max(remaining ?? 0, 0)} kaldı`);
    setSelected([]);
    void load();
    void loadMembers();
  }

  async function stopProduction() {
    if (!supabase) return;
    setNotice(null);
    setError(null);
    setBusy("stop");
    const { data, error: rpcError } = await supabase.rpc("fbtb_stop_production");
    setBusy(null);
    if (rpcError) {
      if (/could not find the function|schema cache|PGRST202/i.test(rpcError.message)) {
        return setError(
          "Durdurma henüz sunucuda yok. supabase/fbtb-uretim-durdur.sql dosyasını bir kez çalıştır.",
        );
      }
      return setError(rpcError.message);
    }
    const row = (data ?? {}) as Record<string, unknown>;
    setNotice(
      `Üretim durduruldu. ${num(row.cancelled)} üye iptal edildi, oluşanlar kaldı. Toplam: ${num(
        row.total,
      )}`,
    );
    void load();
    void loadMembers();
  }

  async function doFollow() {
    if (!supabase) return;
    setNotice(null);
    setError(null);
    const target = draft.followTarget.trim();
    const count = toNumber(draft.followCount, 0);
    if (!target) return setError("Takip edilecek kullanıcı adını yaz.");
    if (count < 1) return setError("Kaç üyenin takip edeceğini yaz.");
    setBusy("follow");

    const pause = (ms: number) => new Promise<void>((resolve) => window.setTimeout(resolve, ms));
    let added = 0;
    let remaining = 0;
    let username = target;
    let failure: string | null = null;

    // Sunucu 20 saniyelik dilimlerde takip yazar; kalan varsa devam edilir.
    for (let i = 0; i < 60; i += 1) {
      await ensureSession();
      const left = Math.max(count - added, 0);
      if (left <= 0) break;

      const { data, error: rpcError } = await supabase.rpc("fbtb_follow_members", {
        p_target: target,
        p_count: left,
      });

      if (rpcError) {
        if (/failed to fetch|network|load failed/i.test(rpcError.message)) {
          failure = "Bağlantı koptu. Tekrar dene — eklenen takipler korunur.";
        } else if (/statement timeout/i.test(rpcError.message)) {
          failure = "Takip çok uzun sürdü ve kesildi. Daha küçük sayıyla dene.";
        } else {
          failure = rpcError.message;
        }
        break;
      }

      const row = (data ?? {}) as Record<string, unknown>;
      if (row.error === "no_user") {
        failure = `"${target}" kullanıcısı bulunamadı.`;
        break;
      }
      if (row.error === "insufficient") {
        failure = `Yetersiz üye: elinde ${num(row.available)} sahte üye var, ${num(
          row.requested,
        )} istendi. Önce toplu üye oluştur.`;
        break;
      }

      username = String(row.username ?? target);
      added += num(row.added);
      remaining = num(row.remaining);
      setNotice(`${added} üye @${username} kullanıcısını takip etti…`);

      if (remaining <= 0 || num(row.added) === 0) break;
      await pause(300);
    }

    setBusy(null);
    if (failure) {
      if (added > 0) {
        setNotice(`${added} üye @${username} kullanıcısını takip etti. ${failure}`);
      } else {
        setError(failure);
      }
      void load();
      return;
    }

    setNotice(`${added} üye @${username} kullanıcısını takip etti.`);
    void load();
  }

  async function removeFollows() {
    if (!supabase) return;
    setNotice(null);
    setError(null);
    const target = draft.unfollowTarget.trim();
    const all = draft.unfollowAll === "1";
    const count = toNumber(draft.unfollowCount, 0);
    if (!target) return setError("Takipçileri kaldırılacak kullanıcı adını yaz.");
    if (!all && count < 1) return setError("Kaç takipçinin çıkacağını yaz ya da “Hepsi”ni işaretle.");
    setBusy("unfollow");
    const { data, error: rpcError } = await supabase.rpc("fbtb_unfollow_members", {
      p_target: target,
      p_count: all ? 1 : count,
      p_all: all,
    });
    setBusy(null);
    if (rpcError) return setError(rpcError.message);
    const row = (data ?? {}) as Record<string, unknown>;
    if (row.error === "no_user") return setError(`"${target}" kullanıcısı bulunamadı.`);
    if (row.error === "none") {
      return setError(`@${target} kullanıcısını takip eden sahte üye yok.`);
    }
    setNotice(
      `@${String(row.username ?? target)}: ${num(row.removed)} takip kaldırıldı. Kalan sahte üye takibi: ${num(
        row.remaining,
      )}`,
    );
    void load();
  }

  async function sendMessages() {
    if (!supabase) return;
    setNotice(null);
    setError(null);
    const target = draft.dmTarget.trim();
    const count = toNumber(draft.dmCount, 0);
    if (!target) return setError("Mesaj gönderilecek kişinin kullanıcı adını yaz.");
    if (!draft.dmListing) return setError("Önce bir ilan seç.");
    if (count < 1) return setError("Kaç üyenin mesaj göndereceğini yaz.");
    setBusy("dm");
    const { data, error: rpcError } = await supabase.rpc("fbtb_message_listing", {
      p_target: target,
      p_listing: draft.dmListing,
      p_count: count,
    });
    setBusy(null);
    if (rpcError) return setError(rpcError.message);
    const row = (data ?? {}) as Record<string, unknown>;
    if (row.error === "no_user") return setError(`"${target}" kullanıcısı bulunamadı.`);
    if (row.error === "no_listing") return setError("Seçilen ilan bulunamadı (kaldırılmış olabilir).");
    setNotice(`${num(row.sent)} üye @${String(row.username ?? target)} kişisine mesaj gönderdi.`);
    void load();
  }

  async function searchUsers(q: string) {
    update({ followTarget: q });
    if (!supabase || q.trim().length < 2) {
      setUserHits([]);
      return;
    }
    const { data } = await supabase.rpc("fbtb_search_users", { p_q: q.trim() });
    setUserHits(((data ?? []) as UserHit[]).slice(0, 5));
  }

  async function searchListings(q: string) {
    setListingQuery(q);
    if (!supabase) return;
    const { data } = await supabase.rpc("fbtb_search_listings", { p_q: q.trim() });
    setListingHits(((data ?? []) as ListingHit[]).slice(0, 5));
  }

  if (!state) {
    return (
      <div className="w-full rounded-2xl border border-[#7c3aed]/40 bg-[#140b26]/80 p-4">
        <p className="py-6 text-center text-xs text-muted-2">Menü yükleniyor…</p>
      </div>
    );
  }

  return (
    <div className="w-full overflow-hidden rounded-2xl border border-[#7c3aed]/45 bg-gradient-to-b from-[#160c29] via-[#120a20] to-[#0c0716] shadow-[0_18px_60px_-30px_rgba(124,58,237,0.9)]">
      <div className="flex items-center justify-between gap-2 border-b border-white/10 px-3 py-2.5">
        <div className="min-w-0">
          <p className="text-[0.8rem] font-extrabold text-[#e9d5ff]">FBTB Yönetim Menüsü</p>
          <p className="text-[0.62rem] text-[#a78bfa]">
            {state.members} üye · {state.pending} sırada · {state.follows} takip · {state.messages} mesaj
          </p>
        </div>
        <button
          type="button"
          onClick={() => (state.is_open ? void close() : void reopen())}
          className="shrink-0 rounded-lg border border-white/15 px-2 py-1 text-[0.62rem] font-semibold text-[#c4b5fd] hover:bg-white/10"
        >
          {state.is_open ? "Kapat" : "Menüyü aç"}
        </button>
      </div>

      {!state.is_open ? (
        <p className="px-3 py-4 text-[0.72rem] leading-relaxed text-muted-2">
          Menü kapatıldı. Kaldığın yerden devam etmek için sohbete tekrar{" "}
          <span className="font-semibold text-[#c4b5fd]">/botmenu</span> yaz.
        </p>
      ) : (
        <div className="space-y-2 p-2.5">
          {(notice || error) && (
            <p
              className={`rounded-lg border px-2.5 py-2 text-[0.68rem] leading-relaxed ${
                error
                  ? "border-danger/40 bg-danger/10 text-[#ffb3bb]"
                  : "border-mint/40 bg-mint/10 text-mint"
              }`}
            >
              {error ?? notice}
            </p>
          )}

          {/* 1) Toplu üye oluştur */}
          <section className="rounded-xl border border-white/10 bg-white/[0.03] p-2.5">
            <p className="text-[0.74rem] font-bold text-text">Toplu üye oluştur</p>
            <p className="mt-0.5 text-[0.62rem] leading-relaxed text-muted-2">
              İsim boş bırakılırsa rastgele isim verilir. İsim yazarsan numaralı olur: Kemal1,
              Kemal2, Kemal3… En fazla 1.000.000 üye.
            </p>
            <label className="mt-2 block text-[0.62rem] text-muted">
              Kaç üye?
              <input
                className="field mt-1 h-9 text-[0.78rem]"
                inputMode="numeric"
                value={draft.count}
                onChange={(event) => update({ count: event.target.value.replace(/\D/g, "") })}
                placeholder="10"
              />
            </label>
            <label className="mt-2 block text-[0.62rem] text-muted">
              İsim (opsiyonel)
              <input
                className="field mt-1 h-9 text-[0.78rem]"
                value={draft.name}
                onChange={(event) => update({ name: event.target.value })}
                maxLength={16}
                placeholder="Kemal"
              />
            </label>
            <label className="mt-2 flex cursor-pointer items-center gap-2 text-[0.66rem] text-muted">
              <input
                type="checkbox"
                className="h-3.5 w-3.5 accent-[#a855f7]"
                checked={draft.visible === "1"}
                onChange={(event) => update({ visible: event.target.checked ? "1" : "" })}
              />
              Panel üye listesinde görünsün
            </label>
            <button
              type="button"
              onClick={() => void createMembers()}
              disabled={busy !== null}
              className="mt-2 flex h-9 w-full items-center justify-center gap-2 rounded-lg bg-gradient-to-r from-[#7c3aed] to-[#4c1d95] text-[0.74rem] font-bold text-white disabled:opacity-60"
            >
              {busy === "create" ? <Spinner /> : null} Oluştur
            </button>

            {state.pending > 0 && (
              <div className="mt-2 rounded-lg border border-[#f59e0b]/45 bg-[#f59e0b]/10 p-2">
                <p className="text-[0.64rem] font-semibold text-[#fcd34d]">
                  Üretim sürüyor: {state.pending} üye kaldı
                </p>
                <p className="mt-0.5 text-[0.58rem] leading-relaxed text-[#fcd34d]/80">
                  Kapatmadan da durdurabilirsin. O ana kadar oluşan üyeler silinmez.
                </p>
                <button
                  type="button"
                  onClick={() => void stopProduction()}
                  disabled={busy !== null}
                  className="mt-1.5 flex h-8 w-full items-center justify-center gap-1.5 rounded-lg border border-[#f59e0b]/60 bg-[#f59e0b]/20 text-[0.68rem] font-bold text-[#fcd34d] disabled:opacity-60"
                >
                  {busy === "stop" ? <Spinner /> : null} Üretimi durdur
                </button>
              </div>
            )}
          </section>

          {/* 2) Takip ettir */}
          <section className="rounded-xl border border-white/10 bg-white/[0.03] p-2.5">
            <p className="text-[0.74rem] font-bold text-text">Üyelere takip ettir</p>
            <p className="mt-0.5 text-[0.62rem] leading-relaxed text-muted-2">
              Yazdığın sayı kadar üye takip eder; elindeki üye yetersizse kaç üye olduğu söylenir.
            </p>
            <div className="mt-2 grid grid-cols-2 gap-2">
              <label className="text-[0.62rem] text-muted">
                Kullanıcı adı
                <input
                  className="field mt-1 h-9 text-[0.78rem]"
                  value={draft.followTarget}
                  onChange={(event) => void searchUsers(event.target.value)}
                  placeholder="kullanici"
                  autoComplete="off"
                />
              </label>
              <label className="text-[0.62rem] text-muted">
                Kaç üye?
                <input
                  className="field mt-1 h-9 text-[0.78rem]"
                  inputMode="numeric"
                  value={draft.followCount}
                  onChange={(event) =>
                    update({ followCount: event.target.value.replace(/\D/g, "") })
                  }
                  placeholder="10"
                />
              </label>
            </div>
            {userHits.length > 0 && (
              <div className="mt-1 flex flex-wrap gap-1">
                {userHits.map((hit) => (
                  <button
                    key={hit.id}
                    type="button"
                    onClick={() => {
                      update({ followTarget: hit.username });
                      setUserHits([]);
                    }}
                    className="rounded-full border border-white/15 bg-white/5 px-2 py-0.5 text-[0.62rem] text-muted hover:text-text"
                  >
                    @{hit.username}
                  </button>
                ))}
              </div>
            )}
            <button
              type="button"
              onClick={() => void doFollow()}
              disabled={busy !== null}
              className="mt-2 flex h-9 w-full items-center justify-center gap-2 rounded-lg border border-[#7c3aed]/60 bg-[#7c3aed]/20 text-[0.74rem] font-bold text-[#e9d5ff] disabled:opacity-60"
            >
              {busy === "follow" ? <Spinner /> : null} Takip ettir
            </button>
          </section>

          {/* 3) İlana mesaj gönder */}
          <section className="rounded-xl border border-white/10 bg-white/[0.03] p-2.5">
            <p className="text-[0.74rem] font-bold text-text">İlan hakkında mesaj gönder</p>
            <p className="mt-0.5 text-[0.62rem] leading-relaxed text-muted-2">
              Seçilen üyeler, seçilen kişiye o ilanı sorarak DM atar.
            </p>
            <div className="mt-2 grid grid-cols-2 gap-2">
              <label className="text-[0.62rem] text-muted">
                Kişi (kullanıcı adı)
                <input
                  className="field mt-1 h-9 text-[0.78rem]"
                  value={draft.dmTarget}
                  onChange={(event) => update({ dmTarget: event.target.value })}
                  placeholder="kullanici"
                  autoComplete="off"
                />
              </label>
              <label className="text-[0.62rem] text-muted">
                Kaç üye?
                <input
                  className="field mt-1 h-9 text-[0.78rem]"
                  inputMode="numeric"
                  value={draft.dmCount}
                  onChange={(event) => update({ dmCount: event.target.value.replace(/\D/g, "") })}
                  placeholder="10"
                />
              </label>
            </div>

            <label className="mt-2 block text-[0.62rem] text-muted">
              İlan ara
              <input
                className="field mt-1 h-9 text-[0.78rem]"
                value={listingQuery}
                onChange={(event) => void searchListings(event.target.value)}
                placeholder="ilan başlığı"
                autoComplete="off"
              />
            </label>
            {draft.dmListing && (
              <p className="mt-1 truncate text-[0.62rem] text-mint">
                Seçili: {draft.dmListingLabel || draft.dmListing}
              </p>
            )}
            {listingHits.length > 0 && (
              <div className="mt-1 space-y-1">
                {listingHits.map((hit) => (
                  <button
                    key={hit.id}
                    type="button"
                    onClick={() => {
                      update({
                        dmListing: hit.id,
                        dmListingLabel: hit.title,
                        dmTarget: draft.dmTarget || hit.username,
                      });
                      setListingHits([]);
                    }}
                    className="block w-full truncate rounded-lg border border-white/10 bg-white/5 px-2 py-1.5 text-left text-[0.64rem] text-muted hover:text-text"
                  >
                    {hit.title} · @{hit.username}
                  </button>
                ))}
              </div>
            )}
            <button
              type="button"
              onClick={() => void sendMessages()}
              disabled={busy !== null}
              className="mt-2 flex h-9 w-full items-center justify-center gap-2 rounded-lg border border-[#7c3aed]/60 bg-[#7c3aed]/20 text-[0.74rem] font-bold text-[#e9d5ff] disabled:opacity-60"
            >
              {busy === "dm" ? <Spinner /> : null} Mesaj gönder
            </button>
          </section>

          {/* 4) Verilen takipçileri kaldır */}
          <section className="rounded-xl border border-white/10 bg-white/[0.03] p-2.5">
            <p className="text-[0.74rem] font-bold text-text">Verilen takipçileri kaldır</p>
            <p className="mt-0.5 text-[0.62rem] leading-relaxed text-muted-2">
              Bu sistemle bir kullanıcıya verilmiş sahte üye takiplerini geri alır.
            </p>
            <div className="mt-2 grid grid-cols-2 gap-2">
              <label className="text-[0.62rem] text-muted">
                Kullanıcı adı
                <input
                  className="field mt-1 h-9 text-[0.78rem]"
                  value={draft.unfollowTarget}
                  onChange={(event) => update({ unfollowTarget: event.target.value })}
                  placeholder="kullanici"
                  autoComplete="off"
                />
              </label>
              <label className="text-[0.62rem] text-muted">
                Kaç takipçi?
                <input
                  className="field mt-1 h-9 text-[0.78rem]"
                  inputMode="numeric"
                  value={draft.unfollowAll === "1" ? "" : draft.unfollowCount}
                  onChange={(event) =>
                    update({ unfollowCount: event.target.value.replace(/\D/g, "") })
                  }
                  placeholder="10"
                  disabled={draft.unfollowAll === "1"}
                />
              </label>
            </div>
            <label className="mt-2 flex cursor-pointer items-center gap-2 text-[0.66rem] text-muted">
              <input
                type="checkbox"
                className="h-3.5 w-3.5 accent-[#a855f7]"
                checked={draft.unfollowAll === "1"}
                onChange={(event) => update({ unfollowAll: event.target.checked ? "1" : "" })}
              />
              Hepsi (bu kullanıcıya verilen tüm sahte üye takipleri)
            </label>
            <button
              type="button"
              onClick={() => void removeFollows()}
              disabled={busy !== null}
              className="mt-2 flex h-9 w-full items-center justify-center gap-2 rounded-lg border border-[#7c3aed]/60 bg-[#7c3aed]/20 text-[0.74rem] font-bold text-[#e9d5ff] disabled:opacity-60"
            >
              {busy === "unfollow" ? <Spinner /> : null} Takipten çıkar
            </button>
          </section>

          {/* 5) Oluşturulan üyeleri sil */}
          <section className="rounded-xl border border-danger/30 bg-danger/5 p-2.5">
            <div className="flex items-center justify-between gap-2">
              <p className="text-[0.74rem] font-bold text-text">Oluşturulan üyeleri sil</p>
              <span className="shrink-0 text-[0.6rem] text-muted-2">{members.length} üye (liste)</span>
            </div>
            <p className="mt-0.5 text-[0.62rem] leading-relaxed text-muted-2">
              Tek tek sil, istediklerini seçip sil ya da hepsini birden sil.
            </p>

            <div className="mt-2 grid grid-cols-2 gap-1.5">
              <button
                type="button"
                onClick={() => void deleteMembers(selected)}
                disabled={busy !== null || selected.length === 0}
                className="flex h-9 items-center justify-center gap-1.5 rounded-lg border border-white/15 bg-white/5 text-[0.68rem] font-bold text-text disabled:opacity-50"
              >
                {busy === "delete" ? <Spinner /> : null} Seçilenleri sil ({selected.length})
              </button>
              <button
                type="button"
                onClick={() => void deleteAll()}
                disabled={busy !== null}
                className="flex h-9 items-center justify-center gap-1.5 rounded-lg border border-danger/50 bg-danger/15 text-[0.68rem] font-bold text-[#ffb3bb] disabled:opacity-50"
              >
                {busy === "deleteAll" ? <Spinner /> : null} Hepsini sil
              </button>
            </div>

            {deleteProgress && (
              <p className="mt-2 rounded-lg border border-danger/30 bg-danger/10 px-2 py-1.5 text-[0.64rem] font-semibold text-[#ffb3bb]">
                {deleteProgress}
              </p>
            )}

            <div className="mt-2 max-h-44 space-y-1 overflow-y-auto pr-0.5">
              {members.length === 0 ? (
                <p className="px-1 py-2 text-[0.64rem] text-muted-2">
                  Henüz oluşturulmuş üye yok.
                </p>
              ) : (
                members.map((member) => (
                  <div
                    key={member.id}
                    className="flex items-center gap-2 rounded-lg border border-white/10 bg-white/[0.03] px-2 py-1"
                  >
                    <input
                      type="checkbox"
                      checked={selected.includes(member.id)}
                      onChange={() => toggleSelect(member.id)}
                      className="h-3.5 w-3.5 accent-[#a855f7]"
                      aria-label={`@${member.username} seç`}
                    />
                    <span className="min-w-0 flex-1 truncate text-[0.68rem] text-text">
                      @{member.username}
                    </span>
                    <button
                      type="button"
                      onClick={() => {
                        if (window.confirm(`@${member.username} silinsin mi?`)) {
                          void deleteMembers([member.id]);
                        }
                      }}
                      disabled={busy !== null}
                      className="shrink-0 rounded-md px-1.5 py-0.5 text-[0.62rem] font-semibold text-[#ffb3bb] hover:bg-danger/15 disabled:opacity-50"
                    >
                      sil
                    </button>
                  </div>
                ))
              )}
            </div>
          </section>

          <p className="px-1 text-[0.58rem] leading-relaxed text-muted-2">
            Bu menü yalnızca kurucuya görünür. Girdiğin değerler kaydedilir; menüyü kapatsan bile
            /botmenu yazınca kaldığın yerden devam eder.
          </p>
        </div>
      )}
    </div>
  );
}
