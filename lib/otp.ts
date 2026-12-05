"use client";

/**
 * E-posta kodu gönderimlerinde spam/abuse koruması.
 * Kurallar (tarayıcı bazlı):
 *  - İki gönderim arası en az 180 saniye (3 dakika)
 *  - 10 dakikada en fazla 3 gönderim → 10 dakika kilit
 *  - 24 saatte en fazla 6 gönderim → 12 saat kilit
 */

export type OtpPurpose = "reset" | "password" | "delete";

type Entry = { sends: number[]; lockedUntil?: number };
type Store = Record<string, Entry>;

const STORAGE_KEY = "cpms_otp_guard";

const MIN_GAP_MS = 180_000;
const WINDOW_MS = 10 * 60_000;
const WINDOW_MAX = 3;
const LOCK_MS = 10 * 60_000;
const DAY_MS = 24 * 60 * 60_000;
const DAY_MAX = 6;
const DAY_LOCK_MS = 12 * 60 * 60_000;

function keyOf(purpose: OtpPurpose, email: string) {
  return `${purpose}:${email.trim().toLowerCase()}`;
}

function readStore(): Store {
  if (typeof window === "undefined") return {};
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return {};
    const parsed = JSON.parse(raw) as Store;
    return parsed && typeof parsed === "object" ? parsed : {};
  } catch {
    return {};
  }
}

function writeStore(store: Store) {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(store));
  } catch {
    /* depolama kapalıysa sessizce geç */
  }
}

function prune(sends: number[]) {
  const now = Date.now();
  return sends.filter((time) => now - time < DAY_MS);
}

/** Kaç saniye sonra tekrar gönderilebilir (0 = şimdi gönderilebilir). */
export function cooldownSeconds(purpose: OtpPurpose, email: string): number {
  const store = readStore();
  const entry = store[keyOf(purpose, email)];
  if (!entry) return 0;

  const now = Date.now();
  const sends = prune(entry.sends ?? []);

  if (entry.lockedUntil && entry.lockedUntil > now) {
    return Math.ceil((entry.lockedUntil - now) / 1000);
  }

  const last = sends[sends.length - 1];
  if (last && now - last < MIN_GAP_MS) {
    return Math.ceil((MIN_GAP_MS - (now - last)) / 1000);
  }

  return 0;
}

/** Gönderim kaydı: kilitlendiyse kalan saniyeyi döner, kilitlenmediyse 0. */
export function registerSend(purpose: OtpPurpose, email: string): number {
  const store = readStore();
  const key = keyOf(purpose, email);
  const now = Date.now();
  const sends = prune(store[key]?.sends ?? []);

  sends.push(now);

  const inWindow = sends.filter((time) => now - time < WINDOW_MS).length;
  const inDay = sends.length;

  let lockedUntil: number | undefined;
  if (inWindow >= WINDOW_MAX) lockedUntil = now + LOCK_MS;
  if (inDay >= DAY_MAX) lockedUntil = now + DAY_LOCK_MS;

  store[key] = { sends, lockedUntil };
  writeStore(store);

  return lockedUntil ? Math.ceil((lockedUntil - now) / 1000) : 0;
}

/** Elle kilit kaldırma (yalnızca test için). */
export function clearCooldown(purpose: OtpPurpose, email: string) {
  const store = readStore();
  delete store[keyOf(purpose, email)];
  writeStore(store);
}
