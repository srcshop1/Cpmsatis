import type { SupabaseClient } from "@supabase/supabase-js";

export type FollowCounts = { followers: number; following: number };

export type FollowRow = {
  id: string;
  username: string;
  avatar_url: string | null;
  staff_tag: string | null;
  is_bot: boolean | null;
};

export async function loadFollowCounts(
  supabase: SupabaseClient,
  userId: string,
): Promise<FollowCounts> {
  const { data, error } = await supabase.rpc("follow_counts", { p_user: userId });
  if (error || !data) return { followers: 0, following: 0 };
  const row = data as { followers?: number; following?: number };
  return {
    followers: Number(row.followers ?? 0),
    following: Number(row.following ?? 0),
  };
}

export async function isFollowing(
  supabase: SupabaseClient,
  meId: string,
  targetId: string,
): Promise<boolean> {
  const { data, error } = await supabase
    .from("follows")
    .select("follower_id")
    .eq("follower_id", meId)
    .eq("following_id", targetId)
    .maybeSingle();
  if (error) return false;
  return Boolean(data);
}

export async function toggleFollow(
  supabase: SupabaseClient,
  targetId: string,
): Promise<{ ok: boolean; following?: boolean; counts?: FollowCounts; error?: string }> {
  const { data, error } = await supabase.rpc("follow_toggle", { p_target: targetId });
  if (error) return { ok: false, error: error.message };
  const row = (data ?? {}) as {
    following?: boolean;
    counts?: { followers?: number; following?: number };
  };
  return {
    ok: true,
    following: Boolean(row.following),
    counts: {
      followers: Number(row.counts?.followers ?? 0),
      following: Number(row.counts?.following ?? 0),
    },
  };
}

export async function loadFollowList(
  supabase: SupabaseClient,
  userId: string,
  kind: "followers" | "following",
): Promise<FollowRow[]> {
  const { data, error } = await supabase.rpc("follow_list", {
    p_user: userId,
    p_kind: kind,
  });
  if (error) return [];
  return ((data ?? []) as FollowRow[]).map((row) => ({
    ...row,
    is_bot: Boolean(row.is_bot),
  }));
}
