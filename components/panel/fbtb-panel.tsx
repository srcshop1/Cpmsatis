"use client";

import Link from "next/link";
import { useEffect, useMemo, useState } from "react";
import { Spinner } from "@/components/ui/spinner";
import { FramedAvatar, StaffBadge } from "@/components/user-badge";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { prepareAvatar, storageErrorMessage } from "@/lib/image";
import { FBTB_ID } from "@/lib/fbtb";

type Status = { members: number; pending: number; follows: number; messages: number };

const EMPTY_STATUS: Status = { members: 0, pending: 0, follows: 0, messages: 0 };

/** FBTB Bot Yönetimi — yalnızca kurucu görür */
export function FbtbPanel() {
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);
  const [username, setUsername] = useState("FakeMemberTransferBot");
  const [avatar, setAvatar] = useState<string | null>(null);
  const [bio, setBio] = useState("");
  const [status, setStatus] = useState<Status>(EMPTY_STATUS);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [uploading, setUploading] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [chatHref, setChatHref] = useState<string | null>(null);

  useEffect(() => {
    if (!supabase) {
      setLoading(false);
      return;
    }
    let cancelled = false;

    void (async () => {
      const { data } = await supabase
        .from("profiles")
        .select("username, avatar_url, bio")
        .eq("id", FBTB_ID)
        .maybeSingle();

      const { data: statusData } = await supabase.rpc("fbtb_status");

      if (cancelled) return;
      if (data) {
        setUsername((data.username as string | null) ?? "FakeMemberTransferBot");
        setAvatar((data.avatar_url as string | null) ?? null);
        setBio((data.bio as string | null) ?? "");
      }
      if (statusData) {
        const row = statusData as Record<string, unknown>;
        setStatus({
          members: Number(row.members ?? 0),
          pending: Number(row.pending ?? 0),
          follows: Number(row.follows ?? 0),
          messages: Number(row.messages ?? 0),
        });
      }
      setLoading(false);
    })();

    return () => {
      cancelled = true;
    };
  }, [supabase]);

  async function uploadFile(file: File) {
    if (!supabase) return;
    setError(null);
    setUploading(true);
    try {
      const blob = await prepareAvatar(file, 512, 0.88);
      const { data: authData } = await supabase.auth.getUser();
      const uid = authData.user?.id;
      if (!uid) {
        setError("Görsel yüklemek için giriş yapmalısın.");
        return;
      }
      const path = `${uid}/bot/fbtb-${Date.now()}.jpg`;
      const { error: uploadError } = await supabase.storage
        .from("listing-images")
        .upload(path, blob, { contentType: "image/jpeg", upsert: true });
      if (uploadError) {
        setError(storageErrorMessage(uploadError.message));
        return;
      }
      const { data: publicUrl } = supabase.storage.from("listing-images").getPublicUrl(path);
      setAvatar(publicUrl.publicUrl);
      setNotice("Görsel seçildi. Kaydet'e basmayı unutma.");
    } finally {
      setUploading(false);
    }
  }

  async function save() {
    if (!supabase) return;
    setNotice(null);
    setError(null);
    setSaving(true);
    const { error: rpcError } = await supabase.rpc("fbtb_profile_update", {
      p_username: username,
      p_bio: bio,
      p_avatar: avatar ?? "",
    });
    setSaving(false);
    if (rpcError) {
      setError(rpcError.message);
      return;
    }
    setNotice("FBTB profili güncellendi.");
  }

  async function openChat() {
    if (!supabase) return;
    setError(null);
    const { data, error: rpcError } = await supabase.rpc("fbtb_open_chat");
    if (rpcError) {
      setError(rpcError.message);
      return;
    }
    if (typeof data === "string") setChatHref(`/mesajlar/sohbet?id=${data}`);
  }

  if (loading) {
    return (
      <div className="mt-3 card p-4">
        <p className="py-8 text-center text-xs text-muted-2">Yükleniyor…</p>
      </div>
    );
  }

  return (
    <div className="mt-3 space-y-3">
      <div className="card p-4">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h3 className="text-sm font-bold">FBTB Botu</h3>
          <span className="rounded-full border border-[#7c3aed]/50 bg-[#7c3aed]/15 px-2 py-0.5 text-[0.6rem] font-bold text-[#d8c7ff]">
            Yalnız kurucu
          </span>
        </div>
        <p className="mt-1 text-[0.68rem] leading-relaxed text-muted-2">
          Sohbette <span className="font-semibold text-text">/botmenu</span> yazarak yönetim
          menüsünü aç. Bu botu kurucu dışında kimse bulamaz, mesaj gönderemez.
        </p>

        <div className="mt-3 flex items-center gap-3">
          <FramedAvatar
            src={avatar}
            username={username}
            size={64}
            rounded="rounded-2xl"
          />
          <div className="flex flex-col gap-1.5">
            <label className="btn btn-ghost h-9 cursor-pointer px-3 text-[0.7rem]">
              {uploading ? <Spinner /> : "Görseli değiştir"}
              <input
                type="file"
                accept="image/*"
                className="hidden"
                onChange={(event) => {
                  const file = event.target.files?.[0];
                  event.target.value = "";
                  if (file) void uploadFile(file);
                }}
              />
            </label>
            {avatar && (
              <button
                type="button"
                onClick={() => setAvatar(null)}
                className="text-left text-[0.66rem] text-danger"
              >
                Görseli kaldır
              </button>
            )}
            <div className="flex items-center gap-1.5">
              <StaffBadge tag="fbtb" small />
              <span className="text-[0.62rem] text-muted-2">bot etiketi</span>
            </div>
          </div>
        </div>

        <label className="mt-3 block text-[0.7rem] font-semibold text-muted">
          Bot adı
          <input
            className="field mt-1 text-[0.82rem]"
            value={username}
            onChange={(event) => setUsername(event.target.value)}
            maxLength={32}
            placeholder="FakeMemberTransferBot"
          />
        </label>

        <label className="mt-3 block text-[0.7rem] font-semibold text-muted">
          Açıklama
          <textarea
            className="field mt-1 min-h-[92px] resize-y text-[0.82rem]"
            value={bio}
            onChange={(event) => setBio(event.target.value)}
            maxLength={600}
            placeholder="Bot açıklaması…"
          />
        </label>

        {(notice || error) && (
          <p
            className={`mt-2 rounded-lg border px-2.5 py-2 text-[0.7rem] ${
              error ? "border-danger/40 bg-danger/10 text-[#ffb3bb]" : "border-mint/40 bg-mint/10 text-mint"
            }`}
          >
            {error ?? notice}
          </p>
        )}

        <button
          type="button"
          onClick={() => void save()}
          disabled={saving}
          className="btn btn-primary mt-3 h-10 w-full text-[0.8rem]"
        >
          {saving ? <Spinner /> : "Kaydet"}
        </button>
      </div>

      <div className="card p-4">
        <h3 className="text-sm font-bold">Durum</h3>
        <div className="mt-2 grid grid-cols-2 gap-2">
          {[
            { label: "Sahte üye", value: status.members },
            { label: "Sırada", value: status.pending },
            { label: "Takip", value: status.follows },
            { label: "Mesaj", value: status.messages },
          ].map((item) => (
            <div key={item.label} className="rounded-xl border border-line-soft bg-white/3 p-2.5">
              <p className="text-[0.6rem] text-muted-2">{item.label}</p>
              <p className="mt-0.5 text-[0.82rem] font-bold">{item.value}</p>
            </div>
          ))}
        </div>

        <button
          type="button"
          onClick={() => void openChat()}
          className="btn btn-ghost mt-3 h-10 w-full text-[0.78rem]"
        >
          FBTB sohbetini aç (/botmenu)
        </button>
        {chatHref && (
          <Link href={chatHref} className="btn btn-primary mt-2 h-10 w-full text-[0.78rem]">
            Sohbete git
          </Link>
        )}
      </div>
    </div>
  );
}
