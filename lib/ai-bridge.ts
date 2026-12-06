"use client";

/**
 * Yapay zekâ köprüsü yardımcıları.
 * Amaç: HTTP isteği atamayan sohbet yapay zekâları da hesabı yönetebilsin.
 * Yapay zekâ sadece bir komut metni / bağlantı üretir; kullanıcı tek dokunuşla onaylar.
 */

export const AI_TOKEN_KEY = "cpmsatis.ai.token";

export const AI_ACTIONS = [
  "whoami",
  "list_my_listings",
  "list_messages",
  "list_needs_reply",
  "list_orders",
  "update_price",
  "renew_listing",
  "create_listing",
  "update_listing",
  "delete_listing",
  "reply_message",
  "auto_reply_run",
] as const;

export type AiActionName = (typeof AI_ACTIONS)[number];

export type ParsedCommand = {
  action: string;
  payload: Record<string, unknown>;
};

const KEY_MAP: Record<string, string> = {
  listing: "listing_id",
  ilan: "listing_id",
  id: "listing_id",
  listing_id: "listing_id",
  price: "price",
  fiyat: "price",
  title: "title",
  baslik: "title",
  başlık: "title",
  category: "category",
  kategori: "category",
  categories: "categories",
  description: "description",
  aciklama: "description",
  açıklama: "description",
  conversation: "conversation_id",
  conversation_id: "conversation_id",
  sohbet: "conversation_id",
  text: "text",
  mesaj: "text",
  message: "text",
};

function normalizeKey(key: string) {
  const lower = key.trim().toLowerCase();
  return KEY_MAP[lower] ?? lower;
}

function coerce(key: string, raw: string): unknown {
  const value = raw.trim();
  if (key === "price") {
    const clean = value.replace(/\./g, "").replace(/,/g, ".").replace(/[^\d.]/g, "");
    const num = Number(clean);
    return Number.isFinite(num) ? num : value;
  }
  if (key === "categories") {
    return value
      .split(",")
      .map((item) => item.trim())
      .filter(Boolean);
  }
  return value;
}

/** "#update_price?price=300000" / "cpm-ai: update_price fiyat=300000" / JSON */
export function parseCommand(input: string): ParsedCommand | null {
  const raw = (input ?? "").trim();
  if (!raw) return null;

  // JSON biçimi
  if (raw.startsWith("{")) {
    try {
      const parsed = JSON.parse(raw) as { action?: string; payload?: Record<string, unknown> };
      if (parsed.action) {
        return { action: String(parsed.action), payload: parsed.payload ?? {} };
      }
    } catch {
      return null;
    }
  }

  // Bağlantıdan yalnızca hash/query kısmını al
  let text = raw;
  const hashIndex = text.indexOf("#");
  if (hashIndex >= 0) text = text.slice(hashIndex + 1);
  text = text.replace(/^cpm-ai:\s*/i, "").replace(/^\/+/, "");
  text = text.replace(/^ai\/?/i, "");
  if (!text) return null;

  // "action key=value key=value"
  const spaceForm = text.match(/^([a-z_]+)\s+(.+)$/i);
  if (spaceForm && !text.includes("?") && spaceForm[2].includes("=")) {
    const action = spaceForm[1].toLowerCase();
    const payload: Record<string, unknown> = {};
    for (const part of spaceForm[2].split(/[&,\s]+/)) {
      const [k, ...rest] = part.split("=");
      if (!k || rest.length === 0) continue;
      const key = normalizeKey(k);
      payload[key] = coerce(key, decodeURIComponent(rest.join("=")));
    }
    return { action, payload };
  }

  // "action?k=v&k=v"
  const [name, query = ""] = text.split("?");
  const action = decodeURIComponent(name).trim().toLowerCase();
  if (!/^[a-z_]+$/.test(action)) return null;

  const payload: Record<string, unknown> = {};
  const params = new URLSearchParams(query);
  params.forEach((value, key) => {
    const mapped = normalizeKey(key);
    payload[mapped] = coerce(mapped, value);
  });

  return { action, payload };
}

/** Komutu okunur Türkçe cümleye çevirir (onay ekranı için). */
export function describeCommand(command: ParsedCommand, listingTitle?: string, otherUser?: string): string {
  const { action, payload } = command;
  const price = payload.price !== undefined ? `${Number(payload.price).toLocaleString("tr-TR")} CPM` : "";
  const title = (payload.title as string) ?? listingTitle ?? "(seçilen ilan)";

  switch (action) {
    case "whoami":
      return "Anahtarının yetkilerini ve durumunu gösterir.";
    case "list_my_listings":
      return "İlanlarını listeler.";
    case "list_messages":
      return payload.conversation_id ? "Seçilen sohbetin son mesajlarını gösterir." : "Sohbet listesini gösterir.";
    case "list_needs_reply":
      return "Cevap bekleyen sohbetleri listeler.";
    case "list_orders":
      return "Siparişlerini listeler.";
    case "update_price":
      return `"${title}" ilanının fiyatını ${price || "(fiyat girilmedi)"} yapar.`;
    case "renew_listing":
      return `"${title}" ilanını 15 gün daha yayında tutar.`;
    case "create_listing":
      return `Yeni ilan açar: "${String(payload.title ?? "")}" · ${price} · ${String(payload.category ?? "satilik")}.`;
    case "update_listing":
      return `"${title}" ilanını düzenler.`;
    case "delete_listing":
      return `"${title}" ilanını siler (geri alınabilir).`;
    case "reply_message":
      return `${otherUser ? `${otherUser} adlı kullanıcıya` : "Seçilen sohbete"} mesaj yazar: "${String(payload.text ?? "").slice(0, 120)}"`;
    case "auto_reply_run":
      return "Hazır metinle, cevap bekleyen sohbetlere otomatik cevap gönderir.";
    default:
      return `"${action}" işlemini çalıştırır.`;
  }
}

export function isDestructive(action: string) {
  return action === "delete_listing";
}

/** Sonucu yapay zekâya geri yapıştırmak için kısa metin. */
export function resultToText(action: string, data: unknown): string {
  if (!data || typeof data !== "object") return String(data ?? "");
  const value = data as Record<string, unknown>;

  if (action === "list_my_listings" && Array.isArray(value.listings)) {
    const rows = value.listings as Record<string, unknown>[];
    if (rows.length === 0) return "İlan yok.";
    return rows
      .map(
        (row) =>
          `• ${row.title} — ${Number(row.price).toLocaleString("tr-TR")} CPM · ${row.status} · id: ${row.listing_id}`,
      )
      .join("\n");
  }

  if (action === "list_needs_reply" && Array.isArray(value.conversations)) {
    const rows = value.conversations as Record<string, unknown>[];
    if (rows.length === 0) return "Cevap bekleyen sohbet yok.";
    return rows
      .map(
        (row) =>
          `• ${row.with_user}: "${row.last_message}" · ${row.minutes_ago} dk önce · sohbet id: ${row.conversation_id}`,
      )
      .join("\n");
  }

  if (action === "list_messages" && Array.isArray(value.messages)) {
    const rows = value.messages as Record<string, unknown>[];
    return rows
      .reverse()
      .map((row) => `${row.from_me ? "Ben" : "Karşı"}: ${row.body}`)
      .join("\n");
  }

  if (action === "list_messages" && Array.isArray(value.conversations)) {
    const rows = value.conversations as Record<string, unknown>[];
    if (rows.length === 0) return "Sohbet yok.";
    return rows
      .map(
        (row) =>
          `• ${row.with_user}: "${row.last_message}" · okunmamış: ${row.unread} · sohbet id: ${row.conversation_id}`,
      )
      .join("\n");
  }

  if (action === "update_price" && value.ok) {
    return `OK: ${value.title} fiyatı ${Number(value.old_price).toLocaleString("tr-TR")} → ${Number(value.new_price).toLocaleString("tr-TR")} CPM.`;
  }
  if (action === "create_listing" && value.ok) {
    return `OK: ilan oluşturuldu. id: ${value.listing_id} · ${value.title}`;
  }
  if (action === "delete_listing" && value.ok) {
    return "OK: ilan silindi (geri alınabilir).";
  }
  if (action === "reply_message" && value.ok) {
    return "OK: mesaj gönderildi.";
  }
  if (action === "auto_reply_run" && value.ok) {
    return `OK: ${value.sent ?? 0} sohbete otomatik cevap gönderildi.`;
  }

  return JSON.stringify(value, null, 2);
}

export function buildAiLink(command: string) {
  const base =
    typeof window !== "undefined"
      ? `${window.location.origin}${window.location.pathname.replace(/\/ai\/?$/, "")}`
      : "";
  return `${base}/ai/#${command}`;
}
