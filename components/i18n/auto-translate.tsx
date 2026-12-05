"use client";

import { useEffect } from "react";
import { useLang } from "@/lib/i18n";
import { UI_DICT } from "@/components/i18n/dictionary";

/**
 * Site geneli çeviri katmanı.
 * Sözlükte TAM eşleşen metinleri İngilizceye çevirir (kullanıcı içeriğine dokunmaz).
 * Yeni metinler için aşağıdaki sözlüğe anahtar eklemek yeterlidir.
 */
const MANUAL: Record<string, string> = {
  // --- gezinme / genel ---
  "İlanlar": "Listings",
  "Diğer": "More",
  "Mesajlar": "Messages",
  "Profil": "Profile",
  "Bildirimler": "Notifications",
  "Favoriler": "Favorites",
  "Siparişler": "Purchases",
  "Satış": "Sales",
  "Ayarlar": "Settings",
  "Çıkış Yap": "Sign out",
  "Giriş Yap": "Sign in",
  "Kayıt Ol": "Sign up",
  "Giriş": "Sign in",
  "Kayıt": "Sign up",
  "Kaydet": "Save",
  "Kaydediliyor…": "Saving…",
  "Vazgeç": "Cancel",
  "İptal": "Cancel",
  "Sil": "Delete",
  "Düzenle": "Edit",
  "Kapat": "Close",
  "Paylaş": "Share",
  "Gönder": "Send",
  "Gönderiliyor…": "Sending…",
  "Geri": "Back",
  "İleri": "Next",
  "Devam": "Continue",
  "Yenile": "Refresh",
  "Ara": "Search",
  "Filtrele": "Filter",
  "Temizle": "Clear",
  "Uygula": "Apply",
  "Tümü": "All",
  "Evet": "Yes",
  "Hayır": "No",
  "Yükleniyor…": "Loading…",
  "Yükleniyor...": "Loading...",
  "Hata": "Error",
  "Başarılı": "Success",
  "Tamam": "OK",
  "Onayla": "Confirm",
  "Kaldır": "Remove",
  "Ekle": "Add",
  "Yükle": "Upload",
  "Seç": "Select",
  "Bedava": "Free",
  "Ücretsiz": "Free",
  "Ücretli": "Paid",
  "Toplam": "Total",
  "Fiyat": "Price",
  "Adet": "Quantity",
  "Tarih": "Date",
  "Saat": "Time",
  "Durum": "Status",
  "Açıklama": "Description",
  "Başlık": "Title",
  "Mesaj": "Message",
  "Kullanıcı": "User",
  "Kullanıcılar": "Users",
  "Kullanıcı adı": "Username",
  "Şifre": "Password",
  "Şifren": "Password",
  "Şifreni tekrar yaz": "Repeat your password",
  "E-posta": "Email",
  "Ad Soyad": "Full name",
  "Bildirim yok": "No notifications",
  "İlan yok.": "No listings.",
  "İlan bulunamadı": "No listings found",
  "İlan bulunamadı.": "No listings found.",
  "Yayında ilan bulunamadı.": "No active listings found.",
  "İlanı yok.": "No listings yet.",
  "Şu an yayında ilanı yok.": "No active listings right now.",
  "Kullanıcı bulunamadı.": "User not found.",
  "Yetkin yok": "Not allowed",

  // --- ilanlar ---
  "İlan Ver": "Post listing",
  "İlan Oluştur": "Create listing",
  "İlanı Düzenle": "Edit listing",
  "İlan gönder": "Submit listing",
  "İlanlar yüklenemedi": "Could not load listings",
  "İlan yüklenemedi": "Could not load listing",
  "İlanı öne çıkar": "Feature listing",
  "İlanı Öne Çıkar": "Feature listing",
  "Öne çıkarma talebi": "Feature request",
  "Görsel ekle": "Add image",
  "Açıklama ekle": "Add description",
  "İlan hakkında mesaj gönder": "Message about this listing",
  "Satıcı": "Seller",
  "Satıcı yanıtı": "Seller reply",
  "Çevrimiçi satıcı": "Online seller",
  "Yanıt süresi": "Response time",
  "Kategori": "Category",
  "Konum": "Location",
  "Sırala": "Sort",
  "En yeni": "Newest",
  "En eski": "Oldest",
  "Ucuzdan pahalıya": "Low to high",
  "Pahalıdan ucuza": "High to low",

  // --- profil / sosyal ---
  "Profiliniz": "Your profile",
  "Profil fotoğrafını değiştir": "Change profile photo",
  "Takip et": "Follow",
  "Takip Et": "Follow",
  "Takipten çık": "Unfollow",
  "Takipçi": "Followers",
  "Takip edilen": "Following",
  "Takipçiler": "Followers",
  "Takip Yapılanlar": "Following",
  "Mesaj gönder": "Send message",
  "Değerlendirmeler": "Reviews",
  "Değerlendirme": "Review",
  "Puan": "Rating",
  "Yorum": "Comment",
  "Yanıtla": "Reply",
  "Yanıtın": "Your reply",
  "Yorumun (opsiyonel)": "Your comment (optional)",
  "Onaylı Satıcı": "Verified Seller",
  "Güvenilir": "Trusted",
  "Hızlı Teslimat": "Fast delivery",
  "Destekçi": "Supporter",
  "Kurucu": "Owner",
  "Moderatör": "Moderator",
  "Premium": "Premium",
  "Çerçeve": "Frame",
  "Çerçeveler": "Frames",
  "Rozet": "Badge",
  "Rozetler": "Badges",
  "Bot hesabı": "Bot account",
  "Yetkili Vitrini": "Staff showcase",
  "Yetkili onayıyla vitrine çıkan ilanlar": "Listings showcased with staff approval",

  // --- mesajlar ---
  "Sohbet": "Chat",
  "Sohbetler": "Chats",
  "Mesaj yaz": "Write a message",
  "Mesaj yaz…": "Write a message…",
  "Sohbeti temizle": "Clear chat",
  "Gönderildi": "Sent",
  "Okundu": "Read",
  "Okunmadı": "Unread",
  "Tümünü okundu yap": "Mark all as read",
  "Seçimi bırak": "Cancel selection",
  "Seçilenleri sil": "Delete selected",
  "Bildirim seç ve sil": "Select and delete notifications",

  // --- giriş / kayıt ---
  "Hesap oluştur": "Create account",
  "Hesabın var mı?": "Already have an account?",
  "Hesabın yok mu?": "Don't have an account?",
  "Şifremi unuttum": "Forgot my password",
  "Google ile devam et": "Continue with Google",
  "E-posta ile devam et": "Continue with email",

  // --- panel ---
  "Yetkili Paneli": "Staff panel",
  "Üyeler": "Members",
  "Üye": "Member",
  "İlanlar Yönetimi": "Listings management",
  "Bildirim Gönder": "Send notification",
  "Bildirim başlığı": "Notification title",
  "Kullanıcı adı veya e-posta": "Username or email",
  "Kullanıcı adı veya e-posta yaz": "Enter username or email",
  "Rozet Ver / Al": "Grant / remove badge",
  "Hesabı sil": "Delete account",
  "Hesap silinsin mi?": "Delete the account?",
  "Kayıt silinsin mi?": "Delete this record?",
  "Bu işlem geri alınamaz.": "This action cannot be undone.",
  "Limit yok": "No limit",
  "Herkes": "Everyone",
  "Zorunluluğu kaldır": "Remove requirement",
  "Takip zorunlu": "Follow required",
  "Takipten çıkılabilir": "Unfollow allowed",
  "Takipten çıkılabilir mi?": "Can they unfollow?",
  "Kazan": "Claim",
  "Hepsini Takip Et": "Follow all",
  "Ödül": "Reward",
  "Ödüller": "Rewards",
  "Kazanan": "Winner",
  "Kazananlar": "Winners",
  "TalkBot": "TalkBot",

  // --- hatalar / bildirimler ---
  "Bağlantı koptu. Lütfen tekrar dene.": "Connection lost. Please try again.",
  "Lütfen tekrar dene.": "Please try again.",
  "Tekrar dene": "Try again",
  "Giriş gerekli": "Sign-in required",
  "Bulunamadı": "Not found",
  "Bildirin alındı": "Report received",
  "Talebin alındı": "Request received",
  "Bağlantı gönderildi.": "Link sent.",
};

const DICT: Record<string, string> = { ...UI_DICT, ...MANUAL };

const ATTRS = ["placeholder", "title", "aria-label"] as const;

export function AutoTranslate() {
  const { lang } = useLang();

  useEffect(() => {
    if (typeof document === "undefined") return;
    const originals = new Map<Node, string>();
    const attrOriginals = new Map<Element, Record<string, string>>();
    let observer: MutationObserver | null = null;

    const shouldSkip = (node: Node) => {
      let el: Element | null = node.parentElement;
      while (el) {
        const tag = el.tagName;
        if (tag === "SCRIPT" || tag === "STYLE" || tag === "CODE" || tag === "PRE") return true;
        if (el.hasAttribute("data-no-i18n")) return true;
        el = el.parentElement;
      }
      return false;
    };

    const translateNode = (node: Text) => {
      const raw = node.nodeValue ?? "";
      const trimmed = raw.trim();
      if (!trimmed) return;
      if (shouldSkip(node)) return;

      if (!originals.has(node)) {
        const hit = DICT[trimmed];
        if (!hit) return;
        originals.set(node, raw);
        node.nodeValue = raw.replace(trimmed, hit);
      }
    };

    const translateElementAttrs = (element: Element) => {
      if (element.hasAttribute("data-no-i18n")) return;
      for (const attr of ATTRS) {
        const value = element.getAttribute(attr);
        if (!value) continue;
        const hit = DICT[value.trim()];
        if (!hit) continue;
        const store = attrOriginals.get(element) ?? {};
        if (!store[attr]) store[attr] = value;
        attrOriginals.set(element, store);
        element.setAttribute(attr, hit);
      }
    };

    const walk = (root: Node, mode: "translate" | "restore") => {
      if (mode === "restore") {
        for (const [node, original] of originals) node.nodeValue = original;
        for (const [element, store] of attrOriginals) {
          for (const [attr, value] of Object.entries(store)) element.setAttribute(attr, value);
        }
        originals.clear();
        attrOriginals.clear();
        return;
      }

      if (root instanceof Element) translateElementAttrs(root);
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      let current = walker.nextNode();
      while (current) {
        translateNode(current as Text);
        current = walker.nextNode();
      }
      if (root instanceof Element) {
        for (const element of Array.from(root.querySelectorAll("*"))) translateElementAttrs(element);
      }
    };

    if (lang === "en") {
      document.documentElement.lang = "en";
      walk(document.body, "translate");
      // geç yüklenen (hydration sonrası) içerik için birkaç kez daha
      const timers = [150, 500, 1200, 2500].map((ms) => window.setTimeout(() => walk(document.body, "translate"), ms));
      const onLoad = () => walk(document.body, "translate");
      window.addEventListener("load", onLoad);
      observer = new MutationObserver((mutations) => {
        for (const mutation of mutations) {
          mutation.addedNodes.forEach((node) => {
            if (node.nodeType === Node.TEXT_NODE) translateNode(node as Text);
            else if (node.nodeType === Node.ELEMENT_NODE) walk(node, "translate");
          });
          if (mutation.type === "characterData" && mutation.target.nodeType === Node.TEXT_NODE) {
            const node = mutation.target as Text;
            const saved = originals.get(node);
            if (!saved) translateNode(node);
          }
        }
      });
      observer.observe(document.body, {
        childList: true,
        subtree: true,
        characterData: true,
      });
    } else {
      walk(document.body, "restore");
    }

    return () => {
      observer?.disconnect();
      window.removeEventListener("load", () => walk(document.body, "translate"));
      walk(document.body, "restore");
    };
  }, [lang]);

  return null;
}
