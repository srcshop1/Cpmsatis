-- =====================================================================
--  FBTB: üretilen üyeler panel üye listesini bozmasın
--  - Şimdiye kadar üretilmiş tüm sahte üyeler "panelde gizli" işaretlenir
--    (silinmezler, sadece panel listesinde görünmezler).
--  - Sıralama index'i: gerçek üyeler her zaman listenin başında.
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar edilebilir).
-- =====================================================================

update public.profiles
   set hidden_from_panel = true
 where email like 'fbtb.%@cpmsatis.local'
   and coalesce(hidden_from_panel, false) = false;

create index if not exists profiles_hidden_created_idx
  on public.profiles (hidden_from_panel, created_at desc);

notify pgrst, 'reload schema';
