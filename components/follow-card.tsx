"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useState } from "react";
import { FramedAvatar } from "@/components/user-badge";
import { ChevronDownIcon } from "@/components/icons";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import {
  isFollowing,
  loadFollowCounts,
  loadFollowList,
  toggleFollow,
  type FollowCounts,
  type FollowRow,
} from "@/lib/follows";

type Kind = "followers" | "following";

/** Takipçi / takip edilen kartı (profil ve vitrin için ortak) */
export function FollowCard({ userId }: { userId: string }) {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [counts, setCounts] = useState<FollowCounts>({ followers: 0, following: 0 });
  const [meId, setMeId] = useState<string | null>(null);
  const [following, setFollowing] = useState(false);
  const [busy, setBusy] = useState(false);
  const [kind, setKind] = useState<Kind>("followers");
  const [rows, setRows] = useState<FollowRow[]>([]);
  const [loading, setLoading] = useState(true);

  const refresh = useCallback(
    async (nextKind: Kind) => {
      if (!supabase) return;
      setLoading(true);
      const [nextCounts, list] = await Promise.all([
        loadFollowCounts(supabase, userId),
        loadFollowList(supabase, userId, nextKind),
      ]);
      setCounts(nextCounts);
      setRows(list);
      setLoading(false);
    },
    [supabase, userId],
  );

  useEffect(() => {
    if (!supabase) {
      setLoading(false);
      return;
    }
    let alive = true;
    void (async () => {
      const { data } = await supabase.auth.getUser();
      const uid = data.user?.id ?? null;
      if (!alive) return;
      setMeId(uid);

      const nextCounts = await loadFollowCounts(supabase, userId);
      if (!alive) return;
      setCounts(nextCounts);

      if (uid && uid !== userId) {
        const value = await isFollowing(supabase, uid, userId);
        if (!alive) return;
        setFollowing(value);
      }

      const list = await loadFollowList(supabase, userId, "followers");
      if (!alive) return;
      setRows(list);
      setLoading(false);
    })();

    return () => {
      alive = false;
    };
  }, [supabase, userId]);

  async function switchKind(next: Kind) {
    if (next === kind) return;
    setKind(next);
    await refresh(next);
  }

  async function handleToggle() {
    if (!supabase || !meId || busy) return;
    setBusy(true);
    const result = await toggleFollow(supabase, userId);
    setBusy(false);
    if (!result.ok) return;
    setFollowing(Boolean(result.following));
    if (result.counts) setCounts(result.counts);
    if (kind === "followers") await refresh("followers");
  }

  return (
    <div className="card p-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 className="text-sm font-bold">Takip</h2>
        {meId && meId !== userId && (
          <button
            type="button"
            onClick={() => void handleToggle()}
            disabled={busy}
            className={`h-8 rounded-xl px-3 text-[0.7rem] font-bold transition disabled:opacity-60 ${
              following
                ? "border border-line bg-white/4 text-muted"
                : "bg-gradient-to-r from-[#ff9f1c] to-[#ff6a00] text-[#1a0d00]"
            }`}
          >
            {busy ? "…" : following ? "Takipten çık" : "Takip et"}
          </button>
        )}
      </div>

      <div className="mt-2 grid grid-cols-2 gap-1.5">
        <button
          type="button"
          onClick={() => void switchKind("followers")}
          className={`rounded-xl border px-2 py-1.5 text-[0.68rem] font-semibold transition ${
            kind === "followers"
              ? "border-accent/60 bg-accent/10 text-text"
              : "border-line-soft bg-white/3 text-muted"
          }`}
        >
          <span className="font-bold text-text">{counts.followers}</span> takipçi
          <ChevronDownIcon
            width={12}
            height={12}
            className={`ml-1 inline-block transition-transform ${
              kind === "followers" ? "rotate-180" : ""
            }`}
          />
        </button>
        <button
          type="button"
          onClick={() => void switchKind("following")}
          className={`rounded-xl border px-2 py-1.5 text-[0.68rem] font-semibold transition ${
            kind === "following"
              ? "border-accent/60 bg-accent/10 text-text"
              : "border-line-soft bg-white/3 text-muted"
          }`}
        >
          <span className="font-bold text-text">{counts.following}</span> takip
          <ChevronDownIcon
            width={12}
            height={12}
            className={`ml-1 inline-block transition-transform ${
              kind === "following" ? "rotate-180" : ""
            }`}
          />
        </button>
      </div>

      <p className="mt-2 px-1 text-[0.6rem] font-bold uppercase tracking-[0.08em] text-muted-2">
        {kind === "followers" ? "Takipçiler" : "Takip edilenler"}
      </p>

      <div className="mt-1 max-h-56 space-y-1 overflow-y-auto pr-0.5">
        {loading ? (
          <p className="px-1 py-3 text-[0.66rem] text-muted-2">Yükleniyor…</p>
        ) : rows.length === 0 ? (
          <p className="px-1 py-3 text-[0.66rem] text-muted-2">
            {kind === "followers" ? "Henüz takipçi yok." : "Henüz kimseyi takip etmiyor."}
          </p>
        ) : (
          rows.map((row) => (
            <Link
              key={row.id}
              href={`/kullanici/?id=${row.id}`}
              className="flex items-center gap-2 rounded-lg border border-line-soft bg-white/3 px-2 py-1.5 hover:bg-white/6"
            >
              <FramedAvatar src={row.avatar_url} username={row.username} size={26} rounded="rounded-full" />
              <span className="min-w-0 flex-1 truncate text-[0.7rem] font-semibold">
                @{row.username}
              </span>
              {row.staff_tag && (
                <span className="shrink-0 rounded-full border border-line bg-white/5 px-1.5 text-[0.55rem] uppercase text-muted">
                  {row.staff_tag === "fbtb" ? "bot" : row.staff_tag}
                </span>
              )}
            </Link>
          ))
        )}
      </div>
    </div>
  );
}
