"use client";

import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useEffect, useMemo, useState } from "react";
import { AppShell } from "@/components/app-shell";
import { useAuth } from "@/components/auth/auth-provider";
import {
  ChevronDownIcon,
  ChevronLeftIcon,
  FlagIcon,
  MailIcon,
  MoreIcon,
  ShieldIcon,
  StarIcon,
  UserIcon,
  XIcon,
} from "@/components/icons";
import { ListingCard } from "@/components/listing-card";
import { LanguagePicker } from "@/lib/i18n";
import { ConfirmDialog } from "@/components/confirm-dialog";
import { CompactTagList, FramedAvatar, ProfileTagList } from "@/components/user-badge";
import { RichContent } from "@/components/rich-text/rich-editor";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { loadResponseMinutes, responseLabel, type Listing } from "@/lib/listings";
import { averageReviews, loadReviews, type Review, type ReviewAverages } from "@/lib/sales";
import { deleteReviewAsStaff } from "@/lib/admin";
import {
  isFollowing,
  loadFollowCounts,
  loadFollowList,
  toggleFollow,
  type FollowCounts,
  type FollowRow,
} from "@/lib/follows";
import {
  REPORT_REASONS,
  createReport,
  isUserBlocked,
  myStaffRole,
  setUserBlock,
} from "@/lib/social";

type PublicProfile = {
  id: string;
  username: string;
  avatar_url: string | null;
  bio: string | null;
  rating: number | null;
  review_count: number | null;
  sales_count: number | null;
  verified_seller: boolean | null;
  staff_tag: string | null;
  equipped_frame: string | null;
  is_bot?: boolean | null;
  last_seen_at?: string | null;
  created_at: string;
};

const PROFILE_COLUMNS =
  "id, username, avatar_url, bio, rating, review_count, sales_count, verified_seller, staff_tag, equipped_frame, is_bot, last_seen_at, created_at";

const PROFILE_COLUMNS_SAFE =
  "id, username, avatar_url, bio, rating, review_count, sales_count, verified_seller, staff_tag, equipped_frame, last_seen_at, created_at";

const LISTING_COLUMNS = "id, title, price, category, categories, images, featured_until, created_at, seller_id";

export function UserProfileClient() {
  const searchParams = useSearchParams();
  const userId = searchParams?.get("id") ?? "";
  const { user } = useAuth();
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);

  const [profile, setProfile] = useState<PublicProfile | null>(null);
  const [tags, setTags] = useState<string[]>([]);
  const [responseMinutes, setResponseMinutes] = useState<number | null>(null);
  const [listings, setListings] = useState<Listing[]>([]);
  const [reviews, setReviews] = useState<Review[]>([]);
  const [averages, setAverages] = useState<ReviewAverages | null>(null);
  const [loading, setLoading] = useState(true);
  const [menuOpen, setMenuOpen] = useState(false);
  const [blocked, setBlocked] = useState(false);
  const [blockBusy, setBlockBusy] = useState(false);
  const [reportOpen, setReportOpen] = useState(false);
  const [reportReason, setReportReason] = useState(REPORT_REASONS[0]);
  const [reportDetails, setReportDetails] = useState("");
  const [reportDone, setReportDone] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [staffRole, setStaffRole] = useState<string | null>(null);
  const [removeReview, setRemoveReview] = useState<Review | null>(null);
  const [followCounts, setFollowCounts] = useState<FollowCounts>({ followers: 0, following: 0 });
  const [following, setFollowing] = useState(false);
  const [followBusy, setFollowBusy] = useState(false);
  const [followList, setFollowList] = useState<"followers" | "following" | null>(null);
  const [followRows, setFollowRows] = useState<FollowRow[]>([]);
  const [removing, setRemoving] = useState(false);

  useEffect(() => {
    if (!supabase || !user) return;
    let alive = true;
    void myStaffRole(supabase).then((value) => {
      if (alive) setStaffRole(value);
    });
    return () => {
      alive = false;
    };
  }, [supabase, user]);

  useEffect(() => {
    if (!supabase || !userId) {
      setLoading(false);
      return;
    }
    let cancelled = false;

    const load = async () => {
      let { data, error } = await supabase
        .from("profiles")
        .select(PROFILE_COLUMNS)
        .eq("id", userId)
        .maybeSingle();

      if (error) {
        const retry = await supabase
          .from("profiles")
          .select(
            "id, username, avatar_url, rating, review_count, sales_count, verified_seller, is_bot, created_at",
          )
          .eq("id", userId)
          .maybeSingle();
        data = retry.data as typeof data;
      }

      if (cancelled) return;
      const row = (data ?? null) as PublicProfile | null;
      setProfile(row);
      if (row) {
        void loadFollowCounts(supabase, row.id).then((counts) => {
          if (!cancelled) setFollowCounts(counts);
        });
        if (user?.id && user.id !== row.id) {
          void isFollowing(supabase, user.id, row.id).then((value) => {
            if (!cancelled) setFollowing(value);
          });
        }
      }

      if (!row) {
        setLoading(false);
        return;
      }

      const seller = {
        id: row.id,
        username: row.username,
        avatar_url: row.avatar_url,
        sales_count: row.sales_count,
        rating: row.rating,
        review_count: row.review_count,
        verified_seller: row.verified_seller,
        staff_tag: row.staff_tag,
        equipped_frame: row.equipped_frame,
        last_seen_at: row.last_seen_at ?? null,
      };

      const [{ data: tagRows }, listingResult, reviewRows] = await Promise.all([
        supabase.from("user_tags").select("tag").eq("user_id", row.id),
        supabase
          .from("listings")
          .select(LISTING_COLUMNS)
          .eq("seller_id", row.id)
          .eq("status", "active")
          .order("created_at", { ascending: false })
          .limit(24),
        loadReviews(supabase, { sellerId: row.id }, 20),
      ]);

      if (cancelled) return;

      setTags(((tagRows ?? []) as { tag: string }[]).map((item) => item.tag));
      setListings(
        (((listingResult.data ?? []) as unknown) as Omit<Listing, "seller">[]).map((item) => ({
          ...item,
          seller,
        })),
      );
      setReviews(reviewRows);
      setAverages(averageReviews(reviewRows));
      setLoading(false);

      if (user?.id && user.id !== row.id) {
        setBlocked(await isUserBlocked(supabase, user.id, row.id));
      }

      const minutes = await loadResponseMinutes(supabase, row.id);
      if (!cancelled) setResponseMinutes(minutes);
    };

    void load();
    return () => {
      cancelled = true;
    };
  }, [supabase, userId, user?.id]);

  async function handleFollow() {
    if (!supabase || !user || !profile || followBusy) return;
    setFollowBusy(true);
    const result = await toggleFollow(supabase, profile.id);
    setFollowBusy(false);
    if (!result.ok) {
      setNotice(result.error ?? "Takip işlemi tamamlanamadı.");
      return;
    }
    setFollowing(Boolean(result.following));
    if (result.counts) setFollowCounts(result.counts);
    setNotice(result.following ? "Takip edildi." : "Takipten çıkıldı.");
  }

  async function openFollowList(kind: "followers" | "following") {
    if (!supabase || !profile) return;
    if (followList === kind) {
      setFollowList(null);
      return;
    }
    setFollowList(kind);
    setFollowRows(await loadFollowList(supabase, profile.id, kind));
  }

  async function toggleBlock() {
    if (!supabase || !user || !profile || blockBusy) return;
    setBlockBusy(true);
    setMenuOpen(false);
    const result = await setUserBlock(supabase, user.id, profile.id, !blocked);
    setBlockBusy(false);
    if (result.error) {
      setNotice("İşlem tamamlanamadı. Lütfen tekrar dene.");
      return;
    }
    setBlocked(!blocked);
    setNotice(!blocked ? "Kullanıcı engellendi. Artık mesaj gönderemez." : "Engel kaldırıldı.");
  }

  async function submitReport() {
    if (!supabase || !user || !profile) return;
    const result = await createReport(supabase, {
      reporterId: user.id,
      reportedId: profile.id,
      conversationId: null,
      reason: reportReason,
      details: reportDetails,
    });
    if (result.error) {
      setNotice("Bildiri gönderilemedi. Lütfen tekrar dene.");
      return;
    }
    setReportDone(true);
  }

  if (loading) {
    return (
      <AppShell>
        <p className="mt-6 text-sm text-muted-2">Yükleniyor…</p>
      </AppShell>
    );
  }

  if (!userId || !profile) {
    return (
      <AppShell>
        <div className="card mx-auto mt-8 max-w-md px-6 py-12 text-center">
          <span className="mx-auto grid h-14 w-14 place-items-center rounded-2xl border border-line bg-white/4 text-muted-2">
            <UserIcon width={26} height={26} />
          </span>
          <h1 className="mt-4 text-base font-bold">Profil bulunamadı</h1>
          <p className="mt-1.5 text-sm text-muted-2">Bu kullanıcı silinmiş olabilir.</p>
          <Link href="/ilanlar" className="btn btn-ghost mt-4 h-10 px-4 text-sm">
            İlanlara dön
          </Link>
        </div>
      </AppShell>
    );
  }

  async function removeReviewNow() {
    if (!supabase || !removeReview || !profile) return;
    setRemoving(true);
    const target = removeReview;
    const result = await deleteReviewAsStaff(supabase, target.id);
    setRemoving(false);
    setRemoveReview(null);
    if (result.error) {
      setNotice(result.error);
      return;
    }
    const next = reviews.filter((row) => row.id !== target.id);
    const nextAverages = averageReviews(next);
    setReviews(next);
    setAverages(nextAverages);
    setNotice("Değerlendirme kaldırıldı.");
    // Yıldız/puan hemen düşsün (sunucu değeri gecikse bile)
    setProfile({
      ...profile,
      review_count: next.length,
      rating: next.length > 0 ? Math.round(nextAverages.overall * 100) / 100 : null,
    });
    const { data } = await supabase
      .from("profiles")
      .select("rating, review_count")
      .eq("id", profile.id)
      .maybeSingle();
    if (data) {
      setProfile({
        ...profile,
        rating: (data as { rating: number | null }).rating,
        review_count: (data as { review_count: number | null }).review_count,
      });
    }
  }

  // Puan, gerçekten listelenen değerlendirmeler varsa gösterilir
  const reviewCount = profile.review_count ?? 0;
  const hasRating = reviewCount > 0 && reviews.length > 0 && Number(profile.rating ?? 0) > 0;

  return (
    <AppShell>
      <Link
        href="/mesajlar"
        className="inline-flex items-center gap-1 text-xs font-medium text-muted-2 transition hover:text-text"
      >
        <ChevronLeftIcon width={14} height={14} /> Geri
      </Link>

      {notice && (
        <div className="mt-2 rounded-xl border border-line bg-white/4 px-3.5 py-2.5 text-xs text-muted">
          {notice}
        </div>
      )}

      {blocked && (
        <div className="mt-2 rounded-xl border border-danger/30 bg-danger/10 px-3.5 py-2.5 text-xs text-[#ffb3bb]">
          Bu kullanıcıyı engelledin. Karşılıklı mesaj gönderilemez.
        </div>
      )}

      <div className="mt-4 card p-5">
        <div className="flex items-center justify-between gap-2">
          <h2 className="text-sm font-bold">Dil / Language</h2>
          <span className="text-[0.68rem] text-muted-2">Türkçe · English</span>
        </div>
        <div className="mt-3">
          <LanguagePicker />
        </div>
      </div>

      <div className="mt-2 card p-5">
        <div className="flex items-start gap-3">
          <FramedAvatar
            src={profile.avatar_url}
            username={profile.username}
            frame={profile.equipped_frame}
            size={62}
            rounded="rounded-2xl"
          />
          <div className="min-w-0 flex-1">
            <p className="selectable truncate text-lg font-extrabold">@{profile.username}</p>
            <div className="mt-1.5 flex flex-wrap items-center gap-1.5">
              <ProfileTagList
                staffTag={profile.staff_tag}
                verifiedSeller={profile.verified_seller && !profile.is_bot}
                tags={tags}
                small
              />
              {profile.is_bot && (
                <span className="text-[0.62rem] font-semibold text-[#c4b5fd]">Bot hesabı</span>
              )}
            </div>
          </div>
          {user?.id === profile.id ? (
            <Link href="/profil" className="btn btn-ghost h-8 shrink-0 px-3 text-[0.7rem]">
              Düzenle
            </Link>
          ) : profile.is_bot ? null : (
            <div className="relative shrink-0">
              <button
                type="button"
                onClick={() => setMenuOpen((prev) => !prev)}
                aria-label="Profil menüsü"
                className="grid h-9 w-9 place-items-center rounded-lg border border-line bg-white/4 text-muted transition hover:text-text"
              >
                <MoreIcon width={18} height={18} />
              </button>

              {menuOpen && (
                <>
                  <button
                    type="button"
                    className="fixed inset-0 z-30 cursor-default"
                    onClick={() => setMenuOpen(false)}
                    aria-label="Kapat"
                  />
                  <div className="animate-pop absolute right-0 top-11 z-40 w-48 overflow-hidden rounded-xl border border-line bg-surface shadow-2xl">
                    <button
                      type="button"
                      onClick={() => {
                        setMenuOpen(false);
                        void navigator.clipboard
                          .writeText(profile.id)
                          .then(() => setNotice("Kullanıcı ID'si kopyalandı."))
                          .catch(() => setNotice("ID kopyalanamadı."));
                      }}
                      className="flex w-full items-center gap-2 px-3.5 py-2.5 text-left text-[0.78rem] text-text hover:bg-white/5"
                    >
                      <span className="font-mono text-[0.72rem]">#</span> Kullanıcı ID'sini kopyala
                    </button>
                    <button
                      type="button"
                      onClick={() => void toggleBlock()}
                      className="flex w-full items-center gap-2 px-3.5 py-2.5 text-left text-[0.78rem] text-text hover:bg-white/5"
                    >
                      <ShieldIcon width={15} height={15} /> {blocked ? "Engeli kaldır" : "Engelle"}
                    </button>
                    <button
                      type="button"
                      onClick={() => {
                        setMenuOpen(false);
                        setReportOpen(true);
                        setReportDone(false);
                      }}
                      className="flex w-full items-center gap-2 px-3.5 py-2.5 text-left text-[0.78rem] text-[#ffb3bb] hover:bg-danger/10"
                    >
                      <FlagIcon width={15} height={15} /> Profili bildir
                    </button>
                  </div>
                </>
              )}
            </div>
          )}
        </div>

        {profile.bio &&
          (profile.is_bot ? (
            <RichContent
              html={profile.bio}
              className="mt-3 text-[0.8rem] leading-relaxed text-muted"
            />
          ) : (
            <p className="selectable mt-3 whitespace-pre-line text-[0.8rem] leading-relaxed text-muted">
              {profile.bio}
            </p>
          ))}

        {!profile.is_bot && (
          <div className="mt-3 flex flex-wrap items-center gap-2">
            <button
              type="button"
              onClick={() => void openFollowList("followers")}
              aria-expanded={followList === "followers"}
              className={`inline-flex items-center gap-1.5 rounded-xl border px-2.5 py-1.5 text-[0.68rem] font-semibold transition ${
                followList === "followers"
                  ? "border-accent/60 bg-accent/10 text-text"
                  : "border-line-soft bg-white/3 text-muted"
              }`}
            >
              <span className="font-bold text-text">{followCounts.followers}</span> takipçi
              <ChevronDownIcon
                width={12}
                height={12}
                className={`transition-transform ${followList === "followers" ? "rotate-180" : ""}`}
              />
            </button>
            <button
              type="button"
              onClick={() => void openFollowList("following")}
              aria-expanded={followList === "following"}
              className={`inline-flex items-center gap-1.5 rounded-xl border px-2.5 py-1.5 text-[0.68rem] font-semibold transition ${
                followList === "following"
                  ? "border-accent/60 bg-accent/10 text-text"
                  : "border-line-soft bg-white/3 text-muted"
              }`}
            >
              <span className="font-bold text-text">{followCounts.following}</span> takip
              <ChevronDownIcon
                width={12}
                height={12}
                className={`transition-transform ${followList === "following" ? "rotate-180" : ""}`}
              />
            </button>
            {user?.id && user.id !== profile.id && (
              <button
                type="button"
                onClick={() => void handleFollow()}
                disabled={followBusy}
                className={`h-8 rounded-xl px-3 text-[0.7rem] font-bold transition disabled:opacity-60 ${
                  following
                    ? "border border-line bg-white/4 text-muted"
                    : "bg-gradient-to-r from-[#ff9f1c] to-[#ff6a00] text-[#1a0d00]"
                }`}
              >
                {followBusy ? "…" : following ? "Takipten çık" : "Takip et"}
              </button>
            )}
          </div>
        )}

        {!profile.is_bot && followList && (
          <div className="mt-2 rounded-xl border border-line-soft bg-white/3 p-2">
            <div className="flex items-center justify-between gap-2 px-1">
              <p className="text-[0.62rem] font-bold uppercase tracking-[0.08em] text-muted">
                {followList === "followers" ? "Takipçiler" : "Takip edilenler"}
              </p>
              <button
                type="button"
                onClick={() => setFollowList(null)}
                aria-label="Menüyü kapat"
                className="grid h-5 w-5 place-items-center rounded-md text-muted-2 hover:bg-white/6 hover:text-text"
              >
                <ChevronDownIcon width={12} height={12} className="rotate-180" />
              </button>
            </div>
            {followRows.length === 0 ? (
              <p className="px-1 py-2 text-[0.66rem] text-muted-2">Henüz kimse yok.</p>
            ) : (
              <div className="mt-1 max-h-52 space-y-1 overflow-y-auto">
                {followRows.map((row) => (
                  <Link
                    key={row.id}
                    href={`/kullanici/?id=${row.id}`}
                    className="flex items-center gap-2 rounded-lg px-1.5 py-1 hover:bg-white/5"
                  >
                    <FramedAvatar
                      src={row.avatar_url}
                      username={row.username}
                      size={26}
                      rounded="rounded-full"
                    />
                    <span className="min-w-0 flex-1 truncate text-[0.7rem] font-semibold">
                      @{row.username}
                    </span>
                    <CompactTagList staffTag={row.staff_tag} tags={[]} small />
                  </Link>
                ))}
              </div>
            )}
          </div>
        )}

        {!profile.is_bot && (
        <div className="mt-3 grid grid-cols-2 gap-2">
          <div className="rounded-xl border border-line-soft bg-white/3 p-2.5">
            <p className="text-[0.6rem] text-muted-2">Satıcı durumu</p>
            <p
              className={`mt-0.5 text-[0.78rem] font-bold ${
                profile.verified_seller ? "text-mint" : "text-muted"
              }`}
            >
              {profile.verified_seller ? "Onaylı satıcı" : "Onay bekliyor"}
            </p>
          </div>
          <div className="rounded-xl border border-line-soft bg-white/3 p-2.5">
            <p className="text-[0.6rem] text-muted-2">Başarılı işlem</p>
            <p className="mt-0.5 text-[0.78rem] font-bold">
              {profile.sales_count ?? 0}
              <span className="text-[0.6rem] font-normal text-muted-2"> işlem</span>
            </p>
          </div>
          <div className="rounded-xl border border-line-soft bg-white/3 p-2.5">
            <p className="text-[0.6rem] text-muted-2">Değerlendirme</p>
            <p className="mt-0.5 text-[0.78rem] font-bold">
              {hasRating ? (
                <>
                  {Number(profile.rating).toFixed(1)}
                  <span className="text-[0.6rem] font-normal text-muted-2"> /5 · {reviewCount} yorum</span>
                </>
              ) : (
                <span className="text-muted">Henüz yok</span>
              )}
            </p>
          </div>
          <div className="rounded-xl border border-line-soft bg-white/3 p-2.5">
            <p className="text-[0.6rem] text-muted-2">Yanıt süresi</p>
            <p className="mt-0.5 text-[0.78rem] font-bold">
              {responseMinutes === null ? (
                <span className="text-muted">Bilinmiyor</span>
              ) : responseMinutes < 60 ? (
                <>
                  {Math.max(1, Math.round(responseMinutes))}
                  <span className="text-[0.6rem] font-normal text-muted-2"> dk içinde</span>
                </>
              ) : responseMinutes < 1440 ? (
                <>
                  {Math.round(responseMinutes / 60)}
                  <span className="text-[0.6rem] font-normal text-muted-2"> saat içinde</span>
                </>
              ) : (
                <>
                  {Math.round(responseMinutes / 1440)}
                  <span className="text-[0.6rem] font-normal text-muted-2"> gün içinde</span>
                </>
              )}
            </p>
          </div>
        </div>
        )}

        {!profile.is_bot && (
        <p className="mt-2 flex flex-wrap items-center gap-x-2 gap-y-1 text-[0.64rem] text-muted-2">
          <span>Üyelik: {new Date(profile.created_at).toLocaleDateString("tr-TR")}</span>
          <span>·</span>
          <span>
            {profile.last_seen_at &&
            new Date(profile.last_seen_at).getTime() > Date.now() - 10 * 60 * 1000
              ? "şu an aktif"
              : profile.last_seen_at
                ? `son görülme ${new Date(profile.last_seen_at).toLocaleDateString("tr-TR")}`
                : "son görülme bilinmiyor"}
          </span>
          {responseLabel(responseMinutes) && (
            <>
              <span>·</span>
              <span>{responseLabel(responseMinutes)}</span>
            </>
          )}
        </p>
        )}
      </div>

      {profile.is_bot ? (
        <section className="mt-4 card p-5">
          <h2 className="text-sm font-bold">🤖 Bot hesabı</h2>
          <p className="mt-1.5 text-[0.78rem] leading-relaxed text-muted-2">
            Lumi Bot, CPM Satış'ın resmi bilgi hesabıdır. Hoş geldin mesajı, duyuru, anket ve
            hediyeler gönderir. İlan vermez, satış yapmaz, kendisine mesaj gönderilemez.
          </p>
        </section>
      ) : (
      <section className="mt-4">
        <h2 className="flex items-center gap-2 text-sm font-bold">
          <StarIcon width={16} height={16} className="text-accent" /> İlanları ({listings.length})
        </h2>
        {listings.length === 0 ? (
          <p className="mt-2 card px-4 py-8 text-center text-xs text-muted-2">
            Yayında ilanı yok.
          </p>
        ) : (
          <div className="mt-2 grid grid-cols-1 gap-3 sm:grid-cols-2">
            {listings.map((listing) => (
              <ListingCard key={listing.id} listing={listing} />
            ))}
          </div>
        )}
      </section>
      )}

      {!profile.is_bot && (
      <section className="mt-4 card p-5">
        <div className="flex items-center justify-between">
          <h2 className="flex items-center gap-2 text-sm font-bold">
            <MailIcon width={16} height={16} className="text-accent" /> Değerlendirmeler
          </h2>
          <span className="text-[0.68rem] text-muted-2">{reviewCount} değerlendirme</span>
        </div>

        {averages && averages.count > 0 ? (
          <div className="mt-3 grid grid-cols-2 gap-2 sm:grid-cols-3">
            {[
              ["Memnuniyet", averages.satisfaction],
              ["Güvenilirlik", averages.trust],
              ["İletişim", averages.communication],
              ["Teslimat", averages.delivery],
              ["Genel", averages.overall],
            ].map(([label, value]) => (
              <div
                key={label as string}
                className="rounded-lg border border-line-soft bg-white/3 px-2.5 py-2"
              >
                <p className="text-[0.62rem] text-muted-2">{label}</p>
                <p className="mt-0.5 text-sm font-bold text-accent">
                  {(value as number).toFixed(1)}
                  <span className="text-[0.6rem] font-normal text-muted-2"> /5</span>
                </p>
              </div>
            ))}
          </div>
        ) : (
          <p className="mt-2 text-xs text-muted-2">
            Henüz değerlendirme yok. Onaylanan satışlardan sonra alıcılar puan verir.
          </p>
        )}

        <div className="mt-3 space-y-2">
          {reviews.map((review) => (
            <div key={review.id} className="rounded-xl border border-line-soft bg-white/3 p-3">
              <div className="flex items-center gap-2">
                <FramedAvatar
                  src={review.reviewer?.avatar_url}
                  username={review.reviewer?.username}
                  frame={review.reviewer?.equipped_frame}
                  size={26}
                  rounded="rounded-full"
                />
                <span className="text-[0.75rem] font-semibold">
                  @{review.reviewer?.username ?? "alıcı"}
                </span>
                <span className="ml-auto inline-flex items-center gap-0.5 text-[0.7rem] text-accent">
                  <StarIcon width={11} height={11} /> {review.overall}/5
                </span>
                {staffRole && (
                  <button
                    type="button"
                    onClick={() => setRemoveReview(review)}
                    className="shrink-0 rounded-md border border-danger/40 bg-danger/10 px-2 py-0.5 text-[0.58rem] font-semibold text-[#ffb3bb] hover:bg-danger/20"
                  >
                    Kaldır
                  </button>
                )}
              </div>
              {review.comment && (
                <p className="mt-1.5 text-[0.78rem] leading-relaxed text-muted">{review.comment}</p>
              )}
              {review.reply && (
  <div className="mt-1.5 rounded-lg border-l-2 border-accent/60 bg-white/5 px-2.5 py-1.5">
    <p className="text-[0.6rem] font-semibold text-accent">Satıcı yanıtı</p>
    <p className="mt-0.5 whitespace-pre-line break-words text-[0.74rem] leading-relaxed text-muted">
      {review.reply}
    </p>
  </div>
)}

            </div>
          ))}
        </div>
      </section>
      )}

      {reportOpen && (
        <div className="fixed inset-0 z-[80] flex items-end justify-center sm:items-center">
          <button
            type="button"
            className="absolute inset-0 bg-black/65 backdrop-blur-sm"
            onClick={() => setReportOpen(false)}
            aria-label="Kapat"
          />
          <div className="animate-pop relative max-h-[85vh] w-full max-w-md overflow-y-auto rounded-t-2xl border border-line bg-surface p-5 sm:rounded-2xl">
            <div className="flex items-center justify-between">
              <h2 className="text-base font-bold">Profili bildir</h2>
              <button
                type="button"
                onClick={() => setReportOpen(false)}
                className="grid h-8 w-8 place-items-center rounded-lg text-muted-2 hover:bg-white/5 hover:text-text"
                aria-label="Kapat"
              >
                <XIcon width={16} height={16} />
              </button>
            </div>

            {reportDone ? (
              <div className="py-8 text-center">
                <p className="text-sm font-semibold">Bildirin alındı</p>
                <p className="mt-1 text-xs text-muted-2">Yetkili ekibimiz profili inceleyecek.</p>
                <button
                  type="button"
                  onClick={() => setReportOpen(false)}
                  className="btn btn-ghost mt-4 h-9 px-4 text-xs"
                >
                  Kapat
                </button>
              </div>
            ) : (
              <>
                <p className="mt-1 text-xs text-muted-2">
                  @{profile.username} hakkında bildiri gönder. Yetkililer inceleyecek.
                </p>
                <div className="mt-3 flex flex-wrap gap-1.5">
                  {REPORT_REASONS.map((reason) => (
                    <button
                      key={reason}
                      type="button"
                      onClick={() => setReportReason(reason)}
                      className={`chip ${reportReason === reason ? "chip-active" : ""}`}
                    >
                      {reason}
                    </button>
                  ))}
                </div>
                <textarea
                  value={reportDetails}
                  onChange={(event) => setReportDetails(event.target.value)}
                  rows={4}
                  maxLength={500}
                  placeholder="Detay (isteğe bağlı)"
                  className="field mt-3 resize-none text-[0.8rem] leading-relaxed"
                />
                <div className="mt-3 flex gap-2">
                  <button
                    type="button"
                    onClick={() => setReportOpen(false)}
                    className="btn btn-ghost h-10 flex-1 text-sm"
                  >
                    Vazgeç
                  </button>
                  <button
                    type="button"
                    onClick={() => void submitReport()}
                    className="btn btn-primary h-10 flex-1 text-sm"
                  >
                    Bildir
                  </button>
                </div>
              </>
            )}
          </div>
        </div>
      )}

      <ConfirmDialog
        open={Boolean(removeReview)}
        title="Değerlendirme kaldırılsın mı?"
        description="Bu değerlendirme kalıcı olarak silinecek ve kullanıcının puanı yeniden hesaplanacak."
        confirmLabel="Kaldır"
        danger
        busy={removing}
        onConfirm={removeReviewNow}
        onCancel={() => setRemoveReview(null)}
      />
    </AppShell>
  );
}
