"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";

type Broadcast = {
  id: string;
  kind: string;
  title: string;
  body: string | null;
  image_url: string | null;
  created_at: string;
};

const SEEN_KEY = "cpmsatis.seen_broadcasts";

function loadSeen(): string[] {
  try {
    const raw = window.localStorage.getItem(SEEN_KEY);
    if (!raw) return [];
    const list = JSON.parse(raw);
    return Array.isArray(list) ? list.slice(-40) : [];
  } catch {
    return [];
  }
}

function saveSeen(ids: string[]) {
  try {
    window.localStorage.setItem(SEEN_KEY, JSON.stringify(ids.slice(-40)));
  } catch {
    /* yok say */
  }
}

/**
 * Site üstü bildirim şeridi + tarayıcı (uygulama) bildirimi.
 * app_broadcasts tablosuna eklenen her kayıt canlı olarak düşer.
 */
export function TopBanner() {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [queue, setQueue] = useState<Broadcast[]>([]);
  const [askPerm, setAskPerm] = useState(false);
  const seen = useRef<string[]>([]);

  const show = useCallback((item: Broadcast) => {
    if (!item || !item.id) return;
    if (seen.current.includes(item.id)) return;
    seen.current = [...seen.current, item.id];
    saveSeen(seen.current);
    setQueue((prev) => [...prev, item]);

    // uygulama (tarayıcı) bildirimi
    try {
      if (typeof window !== "undefined" && "Notification" in window) {
        if (Notification.permission === "granted") {
          new Notification(item.title, {
            body: item.body ?? undefined,
            icon: item.image_url ?? undefined,
            tag: item.id,
          });
        } else if (Notification.permission === "default") {
          setAskPerm(true);
        }
      }
    } catch {
      /* yok say */
    }
  }, []);

  useEffect(() => {
    seen.current = loadSeen();
  }, []);

  useEffect(() => {
    if (!supabase) return;

    // son 10 dakikadaki bildirimler (sayfa yenilenince kaçırmamak için)
    void (async () => {
      const { data } = await supabase
        .from("app_broadcasts")
        .select("id, kind, title, body, image_url, created_at")
        .gte("created_at", new Date(Date.now() - 10 * 60 * 1000).toISOString())
        .order("created_at", { ascending: true })
        .limit(5);
      for (const row of (data ?? []) as Broadcast[]) show(row);
    })();

    const channel = supabase
      .channel("app-broadcasts-stream")
      .on(
        "postgres_changes",
        { event: "INSERT", schema: "public", table: "app_broadcasts" },
        (payload) => show(payload.new as Broadcast),
      )
      .subscribe();

    return () => {
      void supabase.removeChannel(channel);
    };
  }, [supabase, show]);

  useEffect(() => {
    if (typeof window === "undefined" || !("Notification" in window)) return;
    setAskPerm(Notification.permission === "default");
  }, []);

  const current = queue[0] ?? null;

  function close() {
    setQueue((prev) => prev.slice(1));
  }

  async function ask() {
    try {
      const result = await Notification.requestPermission();
      setAskPerm(result === "default");
    } catch {
      setAskPerm(false);
    }
  }

  if (!current) {
    if (!askPerm) return null;
    return (
      <div className="fixed bottom-24 left-1/2 z-[70] -translate-x-1/2">
        <button
          type="button"
          onClick={() => void ask()}
          className="rounded-full border border-orange-400/40 bg-orange-500/15 px-3 py-1.5 text-[11px] font-bold text-orange-200 backdrop-blur"
        >
          🔔 Uygulama bildirimlerini aç
        </button>
      </div>
    );
  }

  return (
    <div className="fixed inset-x-0 top-0 z-[90] flex justify-center px-2 pt-2">
      <div className="w-full max-w-xl overflow-hidden rounded-2xl border border-orange-400/40 bg-[#12100c]/95 shadow-2xl backdrop-blur">
        <div className="flex items-start gap-3 p-3">
          {current.image_url ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img
              src={current.image_url}
              alt=""
              className="h-14 w-14 shrink-0 rounded-xl object-cover"
            />
          ) : (
            <span className="grid h-10 w-10 shrink-0 place-items-center rounded-xl bg-orange-500 text-lg font-black text-black">
              🔔
            </span>
          )}
          <div className="min-w-0 flex-1">
            <div className="flex items-center gap-2">
              <span className="rounded-full bg-orange-500/20 px-1.5 py-0.5 text-[9px] font-black uppercase text-orange-200">
                {current.kind === "app" ? "Uygulama" : "Üst bildirim"}
              </span>
            </div>
            <p className="mt-1 truncate text-sm font-black text-white">{current.title}</p>
            {current.body ? (
              <p className="line-clamp-2 text-xs text-white/60">{current.body}</p>
            ) : null}
          </div>
          <button
            type="button"
            onClick={close}
            className="shrink-0 rounded-full bg-white/10 px-2 py-1 text-xs font-black text-white"
          >
            ✕
          </button>
        </div>
        {queue.length > 1 ? (
          <div className="border-t border-white/10 px-3 py-1 text-[10px] font-bold text-white/40">
            +{queue.length - 1} bildirim daha
          </div>
        ) : null}
      </div>
    </div>
  );
}
