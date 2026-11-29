-- =====================================================================
--  FBTB: hızlı temizlik (SQL Editor'de "Running"de kalıyorsa bunu kullan)
--  Amaç: sahte üyelerin HER YERDE görünmemesi. auth.users temizliği
--  ayrı ve isteğe bağlıdır (en altta, parça parça).
--  Supabase > SQL Editor > New query > yapıştır > Run.
-- =====================================================================

set statement_timeout = 0;

-- 0) Takılı kalmış işlem varsa iptal et
select pg_cancel_backend(pid)
  from pg_stat_activity
 where datname = current_database()
   and pid <> pg_backend_pid()
   and state <> 'idle'
   and query ilike '%fbtb.%';

-- 1) Bekleyen üretimi durdur
update public.fbtb_batches
   set requested = made,
       next_run_at = now() + interval '100 years'
 where made < requested;

-- 2) Bağlı kayıtları topluca sil (hızlı, tek cümleler)
delete from public.follows
 where follower_id in (select id from public.profiles where email like 'fbtb.%@cpmsatis.local')
    or following_id in (select id from public.profiles where email like 'fbtb.%@cpmsatis.local');

delete from public.fbtb_members
 where id in (select id from public.profiles where email like 'fbtb.%@cpmsatis.local');

delete from public.profiles
 where email like 'fbtb.%@cpmsatis.local';

-- 3) Durum
select count(*) as toplam_uye,
       count(*) filter (where email like 'fbtb.%@cpmsatis.local') as sahte_uye
  from public.profiles;

select count(*) as silinecek_auth_kaydi
  from auth.users
 where email like 'fbtb.%@cpmsatis.local';
