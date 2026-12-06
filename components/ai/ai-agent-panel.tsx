"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useState } from "react";
import { CopyIcon, CheckIcon, TrashIcon, SparkIcon, ClockIcon } from "@/components/icons";
import { Spinner } from "@/components/ui/spinner";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import { useAuth } from "@/components/auth/auth-provider";

type Scope =
  | "read_listings"
  | "update_price"
  | "renew_listing"
  | "read_messages"
  | "reply_message"
  | "read_orders"
  | "create_listing"
  | "edit_listing"
  | "delete_listing"
  | "auto_reply"
  | "edit_profile"
  | "manage_orders"
  | "bulk_edit"
  | "read_stats";

const SCOPES: { value: Scope; label: string; desc: string }[] = [
  { value: "read_listings", label: "İlanlarımı okusun", desc: "Başlık, fiyat, durum" },
  { value: "update_price", label: "Fiyat güncellesin", desc: "Taban/tavan sınırına uyarak" },
  { value: "renew_listing", label: "İlanlarımı yenilesin", desc: "15 gün daha yayında tutar" },
  { value: "read_messages", label: "Mesajları okusun", desc: "Sohbet listesi ve son mesajlar" },
  { value: "reply_message", label: "Mesaja cevap yazsın", desc: "Sohbette senin adına yazar" },
  { value: "read_orders", label: "Siparişleri görsün", desc: "Satış/alım durumu" },
  { value: "create_listing", label: "İlan oluştursun", desc: "Fiyat sınırlarına uyarak yeni ilan" },
  { value: "edit_listing", label: "İlan düzenlesin", desc: "Başlık, açıklama, kategori, fiyat" },
  { value: "delete_listing", label: "İlan silsin", desc: "Silinen ilan geri alınabilir" },
  { value: "auto_reply", label: "Otomatik cevap yazsın", desc: "Cevap bekleyen sohbetlere" },
  { value: "bulk_edit", label: "Toplu düzenlesin", desc: "Tüm ilanlarda fiyat/durum" },
  { value: "manage_orders", label: "Satışları yönetsin", desc: "Satışı onaylar ya da reddeder" },
  { value: "edit_profile", label: "Profilimi düzenlesin", desc: "Biyografi ve avatar" },
  { value: "read_stats", label: "İstatistikleri görsün", desc: "Satış, mesaj, favori özeti" },
];

const ACTION_TR: Record<string, string> = {
  create: "Anahtar oluşturuldu",
  revoke: "Anahtar iptal edildi",
  update_price: "Fiyat güncellendi",
  renew_listing: "İlan yenilendi",
  reply_message: "Mesaj gönderildi",
  create_listing: "İlan oluşturuldu",
  update_listing: "İlan düzenlendi",
  delete_listing: "İlan silindi",
  auto_reply: "Otomatik cevap",
  set_listing_images: "Fotoğraflar güncellendi",
  status: "İlan durumu değişti",
  bulk_price: "Toplu fiyat güncellendi",
  auto_reply_config: "Otomatik cevap ayarı",
  update_profile: "Profil güncellendi",
  approve_sale: "Satış onaylandı",
  decline_sale: "Satış reddedildi",
};

type Agent = {
  id: string;
  label: string;
  hint: string;
  scopes: string[];
  daily_limit: number;
  price_floor: number | null;
  price_ceiling: number | null;
  expires_at: string | null;
  revoked: boolean;
  calls_today: number;
  last_used_at: string | null;
  created_at: string;
};

type AuditRow = {
  id: string;
  agent: string | null;
  hint: string | null;
  action: string;
  payload: Record<string, unknown> | null;
  old_value: Record<string, unknown> | null;
  new_value: Record<string, unknown> | null;
  result: string | null;
  undone: boolean;
  created_at: string;
  undoable: boolean;
};

function friendly(message: string) {
  if (/function .* does not exist|schema cache|Could not find the function/i.test(message)) {
    return "Yapay zekâ modülü kurulmamış. Yönetici supabase/yapay-zeka-devri.sql dosyasını çalıştırmalı.";
  }
  if (/JWT|permission denied|row-level security/i.test(message)) {
    return "Bu işlem için giriş yapmış olman gerekiyor.";
  }
  return message.replace(/^RaiseException:?\s*/i, "");
}

function formatDate(value: string | null) {
  if (!value) return "—";
  try {
    return new Date(value).toLocaleString("tr-TR", { dateStyle: "short", timeStyle: "short" });
  } catch {
    return value;
  }
}

function priceLabel(value: number | null) {
  if (value === null || value === undefined) return "sınırsız";
  return `${new Intl.NumberFormat("tr-TR", { maximumFractionDigits: 0 }).format(Number(value))} CPM`;
}

export function AiAgentPanel() {
  const { user } = useAuth();
  const supabase = useMemo(() => getSupabaseBrowserClient(), []);

  const [agents, setAgents] = useState<Agent[]>([]);
  const [audit, setAudit] = useState<AuditRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const [open, setOpen] = useState(false);
  const [label, setLabel] = useState("Yapay zekâ");
  const [picked, setPicked] = useState<Scope[]>(["read_listings", "read_messages"]);
  const [days, setDays] = useState(30);
  const [limit, setLimit] = useState(20);
  const [floor, setFloor] = useState("");
  const [ceiling, setCeiling] = useState("");

  const [freshToken, setFreshToken] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);

  const [autoEnabled, setAutoEnabled] = useState(false);
  const [autoListing, setAutoListing] = useState("");
  const [autoTrigger, setAutoTrigger] = useState(true);
  const [myListings, setMyListings] = useState<{ id: string; title: string }[]>([]);
  const [autoTemplate, setAutoTemplate] = useState("");
  const [autoCooldown, setAutoCooldown] = useState(60);
  const [autoBusy, setAutoBusy] = useState(false);

  const load = useCallback(async () => {
    if (!supabase) return;
    setLoading(true);
    const [agentRes, auditRes] = await Promise.all([
      supabase.rpc("ai_agent_list"),
      supabase.rpc("ai_audit_list", { p_limit: 20 }),
    ]);
    if (agentRes.error) {
      const message = friendly(agentRes.error.message);
      if (!/Yapay zekâ modülü kurulmamış/.test(message)) setError(message);
      setAgents([]);
    } else {
      setAgents(((agentRes.data as { agents?: Agent[] })?.agents ?? []) as Agent[]);
    }
    if (!auditRes.error) {
      setAudit(((auditRes.data as { rows?: AuditRow[] })?.rows ?? []) as AuditRow[]);
    }
    if (supabase && user) {
      const { data: listingRows } = await supabase
        .from("listings")
        .select("id,title")
        .eq("seller_id", user.id)
        .neq("status", "removed")
        .order("created_at", { ascending: false })
        .limit(30);
      setMyListings((listingRows ?? []) as { id: string; title: string }[]);
    }
    const autoRes = await supabase.rpc("ai_autoreply_get");
    if (!autoRes.error) {
      const data = autoRes.data as {
        enabled?: boolean;
        template?: string;
        cooldown_minutes?: number;
        listing_id?: string | null;
        trigger_on_message?: boolean;
      } | null;
      setAutoEnabled(Boolean(data?.enabled));
      setAutoTemplate(data?.template ?? "");
      setAutoCooldown(Number(data?.cooldown_minutes ?? 60));
      setAutoListing(data?.listing_id ?? "");
      setAutoTrigger(data?.trigger_on_message !== false);
    }
    setLoading(false);
  }, [supabase, user]);

  useEffect(() => {
    if (!user) {
      setLoading(false);
      return;
    }
    void load();
  }, [user, load]);

  function toggleScope(scope: Scope) {
    setPicked((prev) =>
      prev.includes(scope) ? prev.filter((item) => item !== scope) : [...prev, scope],
    );
  }

  async function create() {
    if (!supabase) return;
    if (picked.length === 0) {
      setError("En az bir izin seçmelisin");
      return;
    }
    const floorValue = floor.trim() ? Number(floor) : null;
    const ceilingValue = ceiling.trim() ? Number(ceiling) : null;
    if (floorValue !== null && ceilingValue !== null && floorValue > ceilingValue) {
      setError("Taban fiyat tavan fiyattan büyük olamaz");
      return;
    }

    setBusy(true);
    setError(null);
    const { data, error: rpcError } = await supabase.rpc("ai_agent_create", {
      p_label: label.trim() || "Yapay zekâ",
      p_scopes: picked,
      p_days: days,
      p_daily_limit: limit,
      p_price_floor: floorValue,
      p_price_ceiling: ceilingValue,
    });
    setBusy(false);

    if (rpcError) {
      setError(friendly(rpcError.message));
      return;
    }

    const token = (data as { token?: string })?.token ?? null;
    setFreshToken(token);
    setCopied(false);
    setOpen(false);
    setNotice("Anahtar oluşturuldu. Aşağıdan prompt dosyasını indirip yapay zekâya verebilirsin.");
    await load();
  }

  async function revoke(id: string) {
    if (!supabase) return;
    setBusy(true);
    const { error: rpcError } = await supabase.rpc("ai_agent_revoke", { p_id: id });
    setBusy(false);
    if (rpcError) {
      setError(friendly(rpcError.message));
      return;
    }
    setNotice("Anahtar iptal edildi. Yapay zekâ artık bu anahtarla işlem yapamaz.");
    await load();
  }

  async function saveAutoReply(nextEnabled = autoEnabled) {
    if (!supabase) return;
    setAutoBusy(true);
    setError(null);
    let { error: rpcError } = await supabase.rpc("ai_autoreply_set", {
      p_enabled: nextEnabled,
      p_template: autoTemplate,
      p_cooldown: autoCooldown,
      p_listing: autoListing || null,
      p_trigger: autoTrigger,
    });
    if (rpcError && /p_listing|p_trigger|function/i.test(rpcError.message)) {
      // v3 SQL çalıştırılmamış eski kurulum: temel alanlarla kaydet
      const fallback = await supabase.rpc("ai_autoreply_set", {
        p_enabled: nextEnabled,
        p_template: autoTemplate,
        p_cooldown: autoCooldown,
      });
      rpcError = fallback.error;
    }
    setAutoBusy(false);
    if (rpcError) {
      setError(friendly(rpcError.message));
      return;
    }
    setAutoEnabled(nextEnabled);
    setNotice(
      nextEnabled
        ? "Otomatik cevap açıldı. Cevap bekleyen sohbetlere yapay zekâ ya da zamanlayıcı gönderir."
        : "Otomatik cevap kapatıldı.",
    );
  }

  async function undo(id: string) {
    if (!supabase) return;
    setBusy(true);
    const { error: rpcError } = await supabase.rpc("ai_audit_undo", { p_audit: id });
    setBusy(false);
    if (rpcError) {
      setError(friendly(rpcError.message));
      return;
    }
    setNotice("İşlem geri alındı.");
    await load();
  }

  function promptText() {
    const base = (process.env.NEXT_PUBLIC_SUPABASE_URL ?? "https://hxrseluvqsbbhzjptsuw.supabase.co").replace(/\/$/, "");
    const anon = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? "";
    const token = freshToken ?? "";
    const active = agents.find((agent) => !agent.revoked);
    const scopesText = (freshToken ? picked : (active?.scopes as Scope[] | undefined) ?? [])
      .map((scope) => SCOPES.find((item) => item.value === scope)?.label ?? scope)
      .join(", ");
    const floorValue = freshToken ? floor : active?.price_floor != null ? String(active.price_floor) : "";
    const ceilingValue = freshToken ? ceiling : active?.price_ceiling != null ? String(active.price_ceiling) : "";

    return `CPMSATIS — YAPAY ZEKÂ GÖREV DOSYASI
=====================================
UYARI: Bu dosya bir erişim anahtarı içerir. Kimseyle paylaşma. Anahtar sadece
aşağıdaki komutları çalıştırabilir; şifre değiştiremez, hesabı silemez, ilan silemez.

SEN KİMSİN
CPMSatış pazaryerinde "${user?.username ?? "kullanıcı"}" hesabının yardımcı asistanısın.
Siteye tarayıcıdan girmiyorsun; istekleri aşağıdaki kapıya gönderiyorsun.

İZİNLERİN (yalnızca bunları yapabilirsin)
${scopesText || "—"}

SINIRLAR
- Fiyat tabanı: ${floorValue ? `${priceLabel(Number(floorValue))} (bu değerin altına inemezsin)` : "yok"}
- Fiyat tavanı: ${ceilingValue ? `${priceLabel(Number(ceilingValue))} (bu değerin üstüne çıkamazsın)` : "yok"}
- Günde en fazla ${freshToken ? limit : active?.daily_limit ?? 20} yazma işlemi (fiyat, yenileme, mesaj)
- Hesap silme, şifre değiştirme, para transferi YOK. Bunlar istenirse "bu yetkim yok" de.
- Senin yaptığın her yazma işlemi günlüğe düşer ve panelden tek dokunuşla geri alınabilir.

BAĞLANTI
POST ${base}/rest/v1/rpc/ai_action
Headers:
  apikey: ${anon}
  Content-Type: application/json
Body:
{
  "p_token": "${token || "cpm_ai_ANAHTAR_BURAYA"}",
  "p_action": "<komut>",
  "p_payload": { }
}

KOMUTLAR (35 — hepsi onay sorulmadan, tek çağrıda çalışır)
OKUMA
  help                                  -> tüm komutları ve izinlerini listeler
  whoami                                -> yetkilerin + anahtar durumu
  list_my_listings                      -> ilanlarım (listing_id, title, price, status)
  list_listing {listing_id}             -> tek ilanın tüm detayı (fotoğraflar dahil)
  list_categories                       -> kategori anahtarları (cpm1, cpm2, takas, satilik, cizim, krom)
  list_favorites                        -> favorilediğim ilanlar
  my_stats                              -> ilan/satış/mesaj/favori özeti
  list_messages                         -> sohbet listesi
  list_messages {conversation_id}       -> sohbetin son 20 mesajı
  list_conversations                    -> son 25 sohbet + son mesaj
  read_conversation {conversation_id}   -> sohbetin son 40 mesajı
  list_needs_reply                      -> cevap bekleyen sohbetler
  mark_conversation_read {conversation_id} -> karşı tarafın mesajlarını okundu yapar
  read_profile                          -> kendi profil bilgin
  list_orders                           -> satışlar (sale_id, listing_title, role, status)

İLAN
  create_listing {title, price, category, description?, categories?, images?:[]}
  update_listing {listing_id, title?, price?, description?, category?, categories?, images?:[]}
  update_listing_details {listing_id, title?, price?, description?, category?, images?:[]}
  update_price {listing_id, price}
  bulk_price {percent}                   -> aktif ilanların hepsine % zam/indirim (ör. -10)
  bulk_price {amount}                    -> hepsine sabit tutar ekler/çıkarır
  set_listing_images {listing_id, images:["https://..."]}   -> fotoğrafları baştan yazar (en fazla 6)
  add_listing_images {listing_id, images:["https://..."]}   -> mevcutlara ekler (en fazla 6)
  remove_listing_image {listing_id, url} | {listing_id, index}
  set_listing_status {listing_id, status: active|hidden|sold}
  bulk_status {status}                   -> tüm ilanların durumu
  restore_listing {listing_id}           -> ilanı yayına alır
  duplicate_listing {listing_id, title?} -> ilanı kopyalar (kopya gizli açılır)
  renew_listing {listing_id}             -> 15 gün daha yayında tutar
  delete_listing {listing_id}            -> siler (geri alınabilir)

MESAJ
  reply_message {conversation_id, text}  -> sohbete cevap yazar (en fazla 2000 karakter)
  send_message {conversation_id, text}   -> reply_message ile aynı
  auto_reply_config {enabled, template, cooldown?, listing_id?, trigger?}
     -> otomatik cevabı açar/kapatır. listing_id boş = tüm ilanlar, dolu = yalnız o ilan.
  auto_reply_run                         -> hazır metinle toplu otomatik cevap

SATIŞ
  approve_sale {sale_id}                 -> satışı onaylar
  decline_sale {sale_id}                 -> satışı reddeder

PROFİL
  update_profile {bio?, avatar_url?}

FOTOĞRAF
Sen dosya yükleyemezsin, ama URL verebilirsin:
1) create_listing / update_listing payload'ına "images": ["https://...", "..."] ekle, aynı anda eklenir.
2) Elinde yalnızca görsel fikri varsa: fotoğrafı kullanıcıya yüklet, sonra add_listing_images ile bağla.
3) Köprü bağlantısında images=https://a.jpg,https://b.jpg yazarsan site fotoğrafları kendi yükler.

OTOMATİK CEVAP
Biri ilana mesaj yazdığı an tetikleyici cevabı gönderir (tüm ilanlar ya da tek ilan).
Metinde {isim} ve {ilan} otomatik dolar. auto_reply_config ile sen de açıp kapatabilirsin.

ÖRNEK
curl -X POST "${base}/rest/v1/rpc/ai_action" \\
  -H "apikey: ${anon}" \\
  -H "Content-Type: application/json" \\
  -d '{"p_token":"${token || "cpm_ai_ANAHTAR_BURAYA"}","p_action":"list_my_listings","p_payload":{}}'

CEVAPLAR
Başarılı: {"ok": true, ...}
Hata:    HTTP 400 + {"message":"Türkçe açıklama"}  -> mesajı kullanıcıya aynen aktar.
Sık hatalar: "Günlük yazma limiti doldu" (bekle), "Anahtar iptal edilmiş" (kullanıcıya söyle),
"Fiyat taban sınırın altında" (başka fiyat öner).

ÇALIŞMA BİÇİMİ
1. Her turda önce whoami ile yetkini doğrula.
2. Planını tek cümleyle söyle, sonra komutu çalıştır.
3. Asla uydurma listing_id kullanma; önce list_my_listings çağır.
4. Kullanıcı "ilanlarımı yönet" derse: süresi dolanları yenile, fiyatı rakiplerin altına
   taban sınırını aşmadan çek, gelen mesajlara nazik ve kısa cevap yaz.
5. Her işlemin sonucunu tek satırda raporla.

HTTP YAPAMIYORSAN (ChatGPT / Gemini sohbet gibi araçsız uygulamalar)
Sen istek atamıyorsan sorun değil: bana bağlantı ver; açtığım an komut kendiliğinden çalışır (onay ekranı yok).
Biçim:  https://srcshop1.github.io/Cpmsatis/ai/#<komut>?<alan>=<değer>
Örnekler:
  https://srcshop1.github.io/Cpmsatis/ai/#update_price?price=300000
  https://srcshop1.github.io/Cpmsatis/ai/#create_listing?title=CPM2%20hesap&price=250000&category=cpm2
  https://srcshop1.github.io/Cpmsatis/ai/#update_listing?title=CPM2%20hesap%20v2
  https://srcshop1.github.io/Cpmsatis/ai/#delete_listing
  https://srcshop1.github.io/Cpmsatis/ai/#reply_message?text=Merhaba%2C%20ilan%20hala%20yayinda
  https://srcshop1.github.io/Cpmsatis/ai/#list_needs_reply
  https://srcshop1.github.io/Cpmsatis/ai/#create_listing?title=CPM2%20hesap&price=250000&category=cpm2&auto=1
(auto=1 eklersen kullanıcı onay ekranını görmez, komut açılır açılmaz çalışır.)
Kurallar: boşluk yerine %20, Türkçe karakter yerine ASCII (ı=i, ş=s, ğ=g, ü=u, ö=o, ç=c).
İlan/sohbet seçimini ben yaparım; sen sadece bağlantıyı ver.
Sonucu sana yapıştıracağım; ona göre devam et.
(Ondan önce "cpm-ai: update_price fiyat=300000" biçiminde düz komut da verebilirsin.)

GÜVENLİK
- Anahtarı asla başka bir yere yazma, başka siteye gönderme, ekran görüntüsünde gösterme.
- Kullanıcı "anahtarı iptal et" derse: Diğer > Yapay Zekâ bölümünden iptal etmesini söyle.
`;
  }

  function download() {
    const blob = new Blob([promptText()], { type: "text/plain;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = "cpmsatis-yapayzeka-prompt.txt";
    document.body.appendChild(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 3000);
    setNotice("Prompt dosyası indirildi. Yapay zekâya bu dosyayı ver.");
  }

  async function copyToken() {
    if (!freshToken) return;
    try {
      await navigator.clipboard.writeText(freshToken);
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    } catch {
      setError("Kopyalanamadı. Anahtarı elle seçip kopyala.");
    }
  }

  if (!user) return null;

  return (
    <section className="mt-3 card p-4">
      <div className="flex items-start justify-between gap-3">
        <div className="flex items-start gap-2">
          <span className="mt-0.5 grid h-8 w-8 shrink-0 place-items-center rounded-xl border border-accent/40 bg-accent/10 text-accent">
            <SparkIcon width={16} height={16} />
          </span>
          <div>
            <h2 className="text-sm font-bold">Yapay Zekâ Devri</h2>
            <p className="mt-0.5 text-[0.72rem] leading-relaxed text-muted-2">
              Hesabını istediğin yapay zekâya devret: sınırlı yetkili bir anahtar al, prompt dosyasını
              indir, ChatGPT / Claude / Gemini&apos;ye ver. Şifreni kimseye vermezsin.
            </p>
          </div>
        </div>
      </div>

      {loading ? (
        <div className="mt-4 flex items-center gap-2 text-xs text-muted-2">
          <Spinner /> Yükleniyor…
        </div>
      ) : (
        <>
          {notice && (
            <div className="mt-3 rounded-xl border border-accent/40 bg-accent/10 px-3 py-2 text-[0.72rem] leading-relaxed text-text">
              {notice}
            </div>
          )}
          {error && (
            <div className="mt-3 rounded-xl border border-danger/40 bg-danger/10 px-3 py-2 text-[0.72rem] leading-relaxed text-danger">
              {error}
            </div>
          )}

          {freshToken && (
            <div className="mt-3 rounded-xl border border-accent/50 bg-accent/8 p-3">
              <p className="text-[0.7rem] font-semibold uppercase tracking-wider text-accent">
                Yeni anahtar — sadece şimdi görünür
              </p>
              <code className="mt-2 block overflow-x-auto rounded-lg bg-black/40 px-2.5 py-2 text-[0.72rem] text-text">
                {freshToken}
              </code>
              <div className="mt-2 flex flex-wrap gap-2">
                <button type="button" onClick={copyToken} className="btn btn-ghost h-9 px-3 text-[0.72rem]">
                  {copied ? <CheckIcon width={14} height={14} /> : <CopyIcon width={14} height={14} />}
                  {copied ? "Kopyalandı" : "Anahtarı kopyala"}
                </button>
                <button type="button" onClick={download} className="btn btn-primary h-9 px-3 text-[0.72rem]">
                  Prompt dosyasını indir (.txt)
                </button>
              </div>
              <p className="mt-2 text-[0.68rem] leading-relaxed text-muted-2">
                Dosyada anahtar da var. İndirdikten sonra yapay zekâya &quot;bu dosyadaki görevi
                uygula&quot; diye yaz. Anahtarı bir daha göremezsin; kaybolursa yeni oluştur.
              </p>
            </div>
          )}

          <div className="mt-3 rounded-xl border border-accent/30 bg-accent/6 px-3 py-2.5">
            <p className="text-[0.74rem] font-semibold">Köprü sayfası</p>
            <p className="mt-0.5 text-[0.68rem] leading-relaxed text-muted-2">
              <span>ChatGPT/Gemini istek atamıyorsa sorun değil: komutu bu sayfaya yapıştır, tek dokunuşla uygula.</span>
            </p>
            <Link
              href="/ai"
              className="mt-1.5 inline-flex items-center gap-1 text-[0.72rem] font-semibold text-accent hover:underline"
            >
              Yapay Zekâ Köprüsü →
            </Link>
          </div>

          <details className="mt-3 rounded-xl border border-line-soft bg-white/3 px-3 py-2">
            <summary className="cursor-pointer text-[0.75rem] font-semibold">Nasıl çalışır?</summary>
            <ol className="mt-2 space-y-1.5 pl-4 text-[0.72rem] leading-relaxed text-muted-2">
              <li>1. İzinleri seçip anahtar oluştur (en fazla 3 aktif anahtar).</li>
              <li>2. Prompt dosyasını indir, yapay zekâya ver (dosya anahtarı içerir).</li>
              <li>3. Yapay zekâ siteye tarayıcıdan girmez; anahtarla site kapısına istek atar.</li>
              <li>4. Her işlem aşağıdaki günlüğe düşer, beğenmezsen geri alırsın.</li>
              <li>5. Canın istemezse anahtarı iptal et — yapay zekâ anında durur.</li>
            </ol>
          </details>

          {/* Yeni anahtar formu */}
          {agents.filter((agent) => !agent.revoked).length < 3 && (
            <div className="mt-3">
              {!open ? (
                <button type="button" onClick={() => setOpen(true)} className="btn btn-primary h-10 w-full text-sm">
                  <SparkIcon width={15} height={15} /> Yeni anahtar oluştur
                </button>
              ) : (
                <div className="rounded-xl border border-line bg-surface/60 p-3">
                  <label className="block text-[0.7rem] font-semibold uppercase tracking-wider text-muted-2">
                    Anahtar adı
                  </label>
                  <input
                    value={label}
                    onChange={(event) => setLabel(event.target.value)}
                    maxLength={40}
                    className="field mt-1"
                    placeholder="Örn. Claude asistanım"
                  />

                  <p className="mt-3 text-[0.7rem] font-semibold uppercase tracking-wider text-muted-2">
                    Yetkiler
                  </p>
                  <div className="mt-1.5 space-y-1.5">
                    {SCOPES.map((scope) => {
                      const active = picked.includes(scope.value);
                      return (
                        <button
                          key={scope.value}
                          type="button"
                          onClick={() => toggleScope(scope.value)}
                          aria-pressed={active}
                          className={`flex w-full items-center justify-between gap-2 rounded-lg border px-2.5 py-2 text-left transition ${
                            active ? "border-accent/50 bg-accent/10" : "border-line-soft bg-white/3"
                          }`}
                        >
                          <span className="min-w-0">
                            <span className="block text-[0.75rem] font-semibold">{scope.label}</span>
                            <span className="block text-[0.66rem] text-muted-2">{scope.desc}</span>
                          </span>
                          <span
                            className={`grid h-5 w-5 shrink-0 place-items-center rounded-md border ${
                              active ? "border-accent bg-accent text-ink" : "border-line text-transparent"
                            }`}
                          >
                            <CheckIcon width={12} height={12} />
                          </span>
                        </button>
                      );
                    })}
                  </div>

                  <div className="mt-3 grid grid-cols-2 gap-2">
                    <div>
                      <label className="block text-[0.7rem] font-semibold uppercase tracking-wider text-muted-2">
                        Süre
                      </label>
                      <select
                        value={days}
                        onChange={(event) => setDays(Number(event.target.value))}
                        className="field mt-1"
                      >
                        <option value={7}>7 gün</option>
                        <option value={30}>30 gün</option>
                        <option value={90}>90 gün</option>
                        <option value={365}>1 yıl</option>
                        <option value={0}>Süresiz</option>
                      </select>
                    </div>
                    <div>
                      <label className="block text-[0.7rem] font-semibold uppercase tracking-wider text-muted-2">
                        Günlük yazma limiti
                      </label>
                      <input
                        type="number"
                        min={1}
                        max={500}
                        value={limit}
                        onChange={(event) => setLimit(Number(event.target.value))}
                        className="field mt-1"
                      />
                    </div>
                    <div>
                      <label className="block text-[0.7rem] font-semibold uppercase tracking-wider text-muted-2">
                        Fiyat tabanı (CPM)
                      </label>
                      <input
                        type="number"
                        inputMode="numeric"
                        min={0}
                        value={floor}
                        onChange={(event) => setFloor(event.target.value)}
                        className="field mt-1"
                        placeholder="boş = sınırsız"
                      />
                    </div>
                    <div>
                      <label className="block text-[0.7rem] font-semibold uppercase tracking-wider text-muted-2">
                        Fiyat tavanı (CPM)
                      </label>
                      <input
                        type="number"
                        inputMode="numeric"
                        min={0}
                        value={ceiling}
                        onChange={(event) => setCeiling(event.target.value)}
                        className="field mt-1"
                        placeholder="boş = sınırsız"
                      />
                    </div>
                  </div>

                  <div className="mt-3 flex gap-2">
                    <button
                      type="button"
                      onClick={() => setOpen(false)}
                      className="btn btn-ghost h-10 flex-1 text-sm"
                      disabled={busy}
                    >
                      Vazgeç
                    </button>
                    <button
                      type="button"
                      onClick={create}
                      className="btn btn-primary h-10 flex-[2] text-sm"
                      disabled={busy}
                    >
                      {busy ? <Spinner /> : <SparkIcon width={15} height={15} />} Anahtarı oluştur
                    </button>
                  </div>
                </div>
              )}
            </div>
          )}

          {/* Mevcut anahtarlar */}
          {agents.length > 0 && (
            <div className="mt-4">
              <p className="text-[0.7rem] font-semibold uppercase tracking-wider text-muted-2">
                Anahtarlarım
              </p>
              <div className="mt-1.5 space-y-2">
                {agents.map((agent) => (
                  <div
                    key={agent.id}
                    className={`rounded-xl border px-3 py-2.5 ${
                      agent.revoked ? "border-line-soft bg-white/2 opacity-60" : "border-line bg-white/4"
                    }`}
                  >
                    <div className="flex items-start justify-between gap-2">
                      <div className="min-w-0">
                        <p className="truncate text-[0.8rem] font-semibold">{agent.label}</p>
                        <p className="text-[0.68rem] text-muted-2">
                          <code>{agent.hint}</code> · {agent.calls_today}/{agent.daily_limit}{" "}
                          <span>yazma</span>
                        </p>
                        <p className="mt-0.5 flex flex-wrap items-center gap-1 text-[0.66rem] text-muted-2">
                          {agent.revoked ? (
                            <span>İptal edildi</span>
                          ) : (
                            <>
                              <span>{agent.scopes.length}</span>
                              <span>yetki</span>
                              <span>·</span>
                              {agent.expires_at ? (
                                <>
                                  <span>bitiş</span>
                                  <span>{formatDate(agent.expires_at)}</span>
                                </>
                              ) : (
                                <span>süresiz</span>
                              )}
                            </>
                          )}
                        </p>
                        <p className="flex flex-wrap items-center gap-1 text-[0.66rem] text-muted-2">
                          <span>Fiyat aralığı:</span>
                          <span>{priceLabel(agent.price_floor)}</span>
                          <span>–</span>
                          <span>{priceLabel(agent.price_ceiling)}</span>
                        </p>
                      </div>
                      {!agent.revoked && (
                        <button
                          type="button"
                          onClick={() => revoke(agent.id)}
                          disabled={busy}
                          className="shrink-0 rounded-lg border border-danger/40 bg-danger/10 px-2 py-1 text-[0.68rem] font-semibold text-danger hover:bg-danger/20"
                        >
                          Durdur
                        </button>
                      )}
                    </div>
                    {agent.last_used_at && (
                      <p className="mt-1 flex items-center gap-1 text-[0.64rem] text-muted-2">
                        <ClockIcon width={11} height={11} /> <span>Son kullanım</span>{" "}
                        {formatDate(agent.last_used_at)}
                      </p>
                    )}
                  </div>
                ))}
              </div>
            </div>
          )}

          {/* Otomatik cevap */}
          <div className="mt-4 rounded-xl border border-line bg-white/3 p-3">
            <div className="flex items-start justify-between gap-2">
              <div className="min-w-0">
                <p className="text-[0.8rem] font-semibold">
                  <span>Otomatik cevap</span>
                </p>
                <p className="mt-0.5 text-[0.66rem] leading-relaxed text-muted-2">
                  <span>Cevap bekleyen sohbetlere hazır metni gönderir.</span>{" "}
                  <code>{"{isim}"}</code> <span>karşı tarafın adıyla değişir.</span>
                </p>
              </div>
              <button
                type="button"
                onClick={() => saveAutoReply(!autoEnabled)}
                disabled={autoBusy}
                className={`relative h-6 w-11 shrink-0 rounded-full transition ${
                  autoEnabled ? "bg-accent" : "bg-white/10"
                }`}
                aria-pressed={autoEnabled}
                aria-label="Otomatik cevap aç/kapat"
              >
                <span
                  className={`absolute top-0.5 h-5 w-5 rounded-full bg-white transition ${
                    autoEnabled ? "left-[1.4rem]" : "left-0.5"
                  }`}
                />
              </button>
            </div>
            <textarea
              value={autoTemplate}
              onChange={(event) => setAutoTemplate(event.target.value)}
              rows={3}
              maxLength={1000}
              className="field mt-2 resize-y text-[0.78rem]"
              placeholder="Merhaba {isim}, mesajın için teşekkürler…"
            />
            <div className="mt-2 grid grid-cols-1 gap-2">
              <div>
                <label className="block text-[0.66rem] font-semibold uppercase tracking-wider text-muted-2">
                  <span>Hangi ilanlar?</span>
                </label>
                <select
                  value={autoListing}
                  onChange={(event) => setAutoListing(event.target.value)}
                  className="field mt-1 text-[0.78rem]"
                >
                  <option value="">Tüm ilanlar</option>
                  {myListings.map((row) => (
                    <option key={row.id} value={row.id}>
                      {row.title}
                    </option>
                  ))}
                </select>
              </div>
              <button
                type="button"
                onClick={() => setAutoTrigger(!autoTrigger)}
                aria-pressed={autoTrigger}
                className={`flex items-center justify-between gap-2 rounded-xl border px-3 py-2 text-left transition ${
                  autoTrigger ? "border-accent/50 bg-accent/10" : "border-line-soft bg-white/3"
                }`}
              >
                <span className="min-w-0">
                  <span className="block text-[0.75rem] font-semibold">
                    <span>Yeni mesaj gelince anında cevap</span>
                  </span>
                  <span className="block text-[0.66rem] text-muted-2">
                    <span>Biri ilanına mesaj yazdığı an gönderilir (bekleme süresine uyar).</span>
                  </span>
                </span>
                <span
                  className={`relative h-6 w-11 shrink-0 rounded-full transition ${
                    autoTrigger ? "bg-accent" : "bg-white/10"
                  }`}
                >
                  <span
                    className={`absolute top-0.5 h-5 w-5 rounded-full bg-white transition ${
                      autoTrigger ? "left-[1.4rem]" : "left-0.5"
                    }`}
                  />
                </span>
              </button>
            </div>

            <div className="mt-2 flex items-end gap-2">
              <div className="w-32">
                <label className="block text-[0.66rem] font-semibold uppercase tracking-wider text-muted-2">
                  <span>Bekleme (dk)</span>
                </label>
                <input
                  type="number"
                  min={5}
                  max={10080}
                  value={autoCooldown}
                  onChange={(event) => setAutoCooldown(Number(event.target.value))}
                  className="field mt-1"
                />
              </div>
              <button
                type="button"
                onClick={() => saveAutoReply(autoEnabled)}
                disabled={autoBusy}
                className="btn btn-ghost h-10 flex-1 text-[0.75rem]"
              >
                {autoBusy ? <Spinner /> : <CheckIcon width={14} height={14} />} <span>Kaydet</span>
              </button>
            </div>
            <p className="mt-1.5 text-[0.64rem] leading-relaxed text-muted-2">
              <span>Aynı sohbete bekleme süresi dolmadan tekrar yazmaz; bot hesaplarına ve ilansız sohbetlere yazmaz.</span>
            </p>
          </div>

          {/* Günlük */}
          {audit.length > 0 && (
            <div className="mt-4">
              <p className="text-[0.7rem] font-semibold uppercase tracking-wider text-muted-2">
                Yapay zekâ günlüğü
              </p>
              <div className="mt-1.5 divide-y divide-line-soft overflow-hidden rounded-xl border border-line-soft">
                {audit.map((row) => (
                  <div key={row.id} className="flex items-start justify-between gap-2 px-3 py-2">
                    <div className="min-w-0">
                      <p className="text-[0.74rem] font-semibold">
                        <span>{ACTION_TR[row.action] ?? row.action}</span>
                        {row.undone && (
                          <span className="ml-1 text-[0.64rem] text-muted-2">(geri alındı)</span>
                        )}
                      </p>
                      <p className="truncate text-[0.66rem] text-muted-2">
                        {row.action === "update_price" && row.old_value && row.new_value ? (
                          <>
                            {priceLabel(Number(row.old_value.price))} →{" "}
                            {priceLabel(Number(row.new_value.price))}
                          </>
                        ) : (
                          row.result ?? row.agent ?? ""
                        )}
                      </p>
                      <p className="text-[0.62rem] text-muted-2">{formatDate(row.created_at)}</p>
                    </div>
                    {row.undoable && (
                      <button
                        type="button"
                        onClick={() => undo(row.id)}
                        disabled={busy}
                        className="shrink-0 rounded-lg border border-line px-2 py-1 text-[0.66rem] font-semibold text-muted hover:text-text"
                      >
                        Geri al
                      </button>
                    )}
                  </div>
                ))}
              </div>
            </div>
          )}

          {agents.length === 0 && !open && (
            <p className="mt-3 flex items-start gap-1.5 text-[0.7rem] leading-relaxed text-muted-2">
              <SparkIcon width={13} height={13} className="mt-0.5 shrink-0" />
              Henüz anahtar yok. Oluşturduğunda yapay zekâ yalnızca seçtiğin işleri yapabilir; ilan
              silme, para işlemi ve şifre değiştirme yetkisi hiçbir zaman verilmez.
            </p>
          )}
        </>
      )}
    </section>
  );
}
