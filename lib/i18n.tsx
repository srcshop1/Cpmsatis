"use client";

import { createContext, useCallback, useContext, useEffect, useMemo, useState } from "react";

export type Lang = "tr" | "en";

const STORAGE_KEY = "cpmsatis.lang";

type Dict = Record<string, string>;

const tr: Dict = {
  "nav.listings": "İlanlar",
  "nav.other": "Diğer",
  "nav.messages": "Mesajlar",
  "nav.profile": "Profil",
  "nav.notifications": "Bildirimler",
  "profile.language": "Dil",
  "profile.languageDesc": "Site dilini seç. Değişiklik anında uygulanır.",
  "profile.copyId": "Kullanıcı ID'sini kopyala",
  "profile.idCopied": "Kullanıcı ID'si kopyalandı.",
  "common.save": "Kaydet",
  "common.cancel": "Vazgeç",
  "common.loading": "Yükleniyor…",
};

const en: Dict = {
  "nav.listings": "Listings",
  "nav.other": "More",
  "nav.messages": "Messages",
  "nav.profile": "Profile",
  "nav.notifications": "Notifications",
  "profile.language": "Language",
  "profile.languageDesc": "Choose the site language. Applied instantly.",
  "profile.copyId": "Copy user ID",
  "profile.idCopied": "User ID copied.",
  "common.save": "Save",
  "common.cancel": "Cancel",
  "common.loading": "Loading…",
};

const DICTS: Record<Lang, Dict> = { tr, en };

type Ctx = {
  lang: Lang;
  setLang: (lang: Lang) => void;
  t: (key: string, fallback?: string) => string;
};

const LanguageContext = createContext<Ctx>({
  lang: "tr",
  setLang: () => {},
  t: (key, fallback) => fallback ?? key,
});

export function LanguageProvider({ children }: { children: React.ReactNode }) {
  const [lang, setLangState] = useState<Lang>("tr");

  useEffect(() => {
    try {
      const saved = window.localStorage.getItem(STORAGE_KEY);
      if (saved === "en" || saved === "tr") {
        setLangState(saved);
        document.documentElement.lang = saved;
      }
    } catch {
      /* yok say */
    }
  }, []);

  const setLang = useCallback((next: Lang) => {
    setLangState(next);
    try {
      window.localStorage.setItem(STORAGE_KEY, next);
      document.documentElement.lang = next;
    } catch {
      /* yok say */
    }
  }, []);

  const t = useCallback(
    (key: string, fallback?: string) => {
      const dict = DICTS[lang];
      return dict[key] ?? DICTS.tr[key] ?? fallback ?? key;
    },
    [lang],
  );

  const value = useMemo(() => ({ lang, setLang, t }), [lang, setLang, t]);

  return <LanguageContext.Provider value={value}>{children}</LanguageContext.Provider>;
}

export function useLang() {
  return useContext(LanguageContext);
}

/** Profil sayfasındaki dil seçici (bayraklı) */
export function LanguagePicker() {
  const { lang, setLang } = useLang();
  const options: { key: Lang; flag: string; label: string }[] = [
    { key: "tr", flag: "🇹🇷", label: "Türkçe" },
    { key: "en", flag: "🇬🇧", label: "English" },
  ];

  return (
    <div className="flex gap-2">
      {options.map((option) => (
        <button
          key={option.key}
          type="button"
          onClick={() => setLang(option.key)}
          aria-pressed={lang === option.key}
          className={
            lang === option.key
              ? "flex flex-1 items-center justify-center gap-2 rounded-xl border border-orange-400/60 bg-orange-500/15 px-3 py-2.5 text-sm font-black text-orange-200"
              : "flex flex-1 items-center justify-center gap-2 rounded-xl border border-white/10 bg-white/5 px-3 py-2.5 text-sm font-bold text-white/70 hover:bg-white/10"
          }
        >
          <span className="text-lg leading-none">{option.flag}</span>
          {option.label}
        </button>
      ))}
    </div>
  );
}
