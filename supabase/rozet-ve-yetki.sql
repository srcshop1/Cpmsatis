-- =====================================================================
--  ROZET + MOD YETKİ DÜZELTMESİ  (tek dosya)
--  Bölüm 1: Güvenilir / Hızlı Teslimat / Destekçi rozetleri kaydedilsin,
--           Onaylı Satıcı rozeti profille senkron kalsın.
--  Bölüm 2: Moderatör yetkileri daraltılsın (sunucu tarafı zorunlu kurallar).
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar çalıştırılabilir).
--  Not: rozet-duzeltme.sql ve mod-yetki.sql dosyalarını ayrıca çalıştırmana
--  gerek yok; bu dosya ikisinin birleşimidir.
-- =====================================================================

--  ROZET DÜZELTMESİ
--  - Güvenilir / Hızlı Teslimat / Destekçi rozetleri artık kaydediliyor
--  - Onaylı Satıcı rozeti profille senkron
--  Supabase > SQL Editor'e yapıştırıp bir kez çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

-- ---------- BÖLÜM 1) ROZETLER ----------

-- 1.1) user_tags kısıtını 6 rozete genişlet ----------
do $$
declare c record;
begin
  for c in
    select conname from pg_constraint
     where conrelid = 'public.user_tags'::regclass
       and contype = 'c'
       and pg_get_constraintdef(oid) ilike '%tag%'
  loop
    execute format('alter table public.user_tags drop constraint %I', c.conname);
  end loop;
end $$;

alter table public.user_tags
  add constraint user_tags_tag_check check (tag in (
    'vip','premium','verified_seller','trusted','fast','support'
  ));

-- ---------- 2) Rozet verme fonksiyonu (doğrulamalı) ----------
create or replace function public.admin_set_tag(p_user uuid, p_tag text, p_remove boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_tag text := lower(trim(coalesce(p_tag, '')));
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if v_tag not in ('vip','premium','verified_seller','trusted','fast','support') then
    raise exception 'Geçersiz rozet: %', p_tag;
  end if;
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'Kullanıcı bulunamadı';
  end if;

  if p_remove then
    delete from public.user_tags where user_id = p_user and tag = v_tag;
    if v_tag = 'verified_seller' then
      update public.profiles set verified_seller = false where id = p_user;
    end if;
  else
    insert into public.user_tags (user_id, tag, granted_by)
    values (p_user, v_tag, auth.uid())
    on conflict (user_id, tag) do update set granted_by = auth.uid(), granted_at = now();
    if v_tag = 'verified_seller' then
      update public.profiles set verified_seller = true where id = p_user;
    end if;
  end if;
end; $$;
grant execute on function public.admin_set_tag(uuid, text, boolean) to authenticated;

-- ---------- 3) Eski kayıtları profile senkronla ----------
update public.profiles p
   set verified_seller = true
 where coalesce(p.verified_seller, false) = false
   and exists (
     select 1 from public.user_tags t
      where t.user_id = p.id and t.tag = 'verified_seller'
   );

notify pgrst, 'reload schema';

--  MOD PANELİ YETKİ DÜZENLEMESİ
--  Moderatörün yapamayacağı işler sunucu tarafında da kapatılır:
--   1) Herkese bildirim gönderme     -> yalnız kurucu (arayüzde gizli)
--   2) Kullanıcı e-postaları         -> yalnız kurucu (arayüzde gizli)
--   3) Kalıcı askı / askı kaldırma   -> yalnız kurucu
--   4) Hesap silme                   -> yalnız kurucu
--   5) Rozet verme                   -> yalnız kurucu
--   6) Onaylı satıcı onayı           -> yalnız kurucu
--   7) Öne çıkarma onayı             -> yalnız kurucu
--   8) Satışı "say / sayma"          -> yalnız kurucu
--  Supabase > SQL Editor'e yapıştırıp bir kez çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

-- ---------- BÖLÜM 2) MOD YETKİLERİ ----------

-- 2.1) ASKI: mod yalnız 1-7 gün süreli askı verebilir ----------
create or replace function public.admin_set_banned(
  p_user uuid,
  p_banned boolean,
  p_days integer default null,
  p_reason text default null
) returns void language plpgsql security definer set search_path = public as $$
declare
  v_role text := public.my_staff_role();
  v_days integer;
begin
  if v_role is null then raise exception 'Yetkisiz'; end if;
  if p_user = auth.uid() then raise exception 'Kendini askıya alamazsın'; end if;
  if (select role from public.user_roles where user_id = p_user) = 'owner' then
    raise exception 'Kurucu askıya alınamaz';
  end if;
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'Kullanıcı bulunamadı';
  end if;

  if v_role <> 'owner' then
    if not p_banned then
      raise exception 'Askı kaldırma yalnızca kurucuya açık';
    end if;
    if p_days is null or p_days <= 0 then
      raise exception 'Moderatör yalnızca süreli askı verebilir (1-7 gün)';
    end if;
  end if;

  if p_banned then
    v_days := case
      when p_days is null or p_days <= 0 then null
      else least(greatest(p_days, 1), 3650)
    end;
    if v_role <> 'owner' then
      v_days := least(greatest(coalesce(p_days, 1), 1), 7);
    end if;

    update public.profiles
       set banned = true,
           banned_until = case
             when v_days is null then null
             else now() + make_interval(days => v_days)
           end,
           ban_reason = nullif(trim(coalesce(p_reason, '')), ''),
           banned_by = auth.uid()
     where id = p_user;

    update public.listings set status = 'hidden'
     where seller_id = p_user and status = 'active';
  else
    update public.profiles
       set banned = false, banned_until = null, ban_reason = null, banned_by = null
     where id = p_user;
  end if;
end; $$;
grant execute on function public.admin_set_banned(uuid, boolean, integer, text) to authenticated;

-- ---------- 2) HESAP SİLME: yalnız kurucu ----------
create or replace function public.admin_delete_account(p_user uuid)
returns text language plpgsql security definer set search_path = public, auth as $$
declare v_role text;
begin
  if public.my_staff_role() is distinct from 'owner' then
    raise exception 'Hesap silme yalnızca kurucuya açık';
  end if;
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_user = auth.uid() then raise exception 'Kendi hesabını silemezsin'; end if;

  select role into v_role from public.user_roles where user_id = p_user;
  if v_role = 'owner' then raise exception 'Kurucu hesabı silinemez'; end if;

  begin
    delete from auth.users where id = p_user;
  exception when others then
    null;
  end;

  delete from public.profiles where id = p_user;

  if exists (select 1 from auth.users where id = p_user) then
    insert into public.account_cleanup (user_id) values (p_user)
    on conflict (user_id) do nothing;
  else
    delete from public.account_cleanup where user_id = p_user;
  end if;

  if exists (select 1 from public.profiles where id = p_user) then
    raise exception 'Hesap silinemedi';
  end if;

  return case when exists (select 1 from auth.users where id = p_user) then 'profil' else 'tam' end;
end; $$;
grant execute on function public.admin_delete_account(uuid) to authenticated;

-- ---------- 3) ROZET VERME: yalnız kurucu ----------
create or replace function public.admin_set_tag(p_user uuid, p_tag text, p_remove boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_tag text := lower(trim(coalesce(p_tag, '')));
begin
  if public.my_staff_role() is distinct from 'owner' then
    raise exception 'Rozet verme yalnızca kurucuya açık';
  end if;
  if v_tag not in ('vip','premium','verified_seller','trusted','fast','support') then
    raise exception 'Geçersiz rozet: %', p_tag;
  end if;
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'Kullanıcı bulunamadı';
  end if;

  if p_remove then
    delete from public.user_tags where user_id = p_user and tag = v_tag;
    if v_tag = 'verified_seller' then
      update public.profiles set verified_seller = false where id = p_user;
    end if;
  else
    insert into public.user_tags (user_id, tag, granted_by)
    values (p_user, v_tag, auth.uid())
    on conflict (user_id, tag) do update set granted_by = auth.uid(), granted_at = now();
    if v_tag = 'verified_seller' then
      update public.profiles set verified_seller = true where id = p_user;
    end if;
  end if;
end; $$;
grant execute on function public.admin_set_tag(uuid, text, boolean) to authenticated;

-- ---------- 4) ÖNE ÇIKARMA: yalnız kurucu ----------
create or replace function public.admin_feature_listing(p_listing uuid, p_days integer)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.my_staff_role() is distinct from 'owner' then
    raise exception 'Öne çıkarma yalnızca kurucuya açık';
  end if;
  update public.listings
     set featured_until = now() + make_interval(days => greatest(1, least(p_days, 30)))
   where id = p_listing;
end; $$;
grant execute on function public.admin_feature_listing(uuid, integer) to authenticated;

-- ---------- 5) SATIŞI SAY / SAYMA: yalnız kurucu ----------
create or replace function public.admin_set_sale_counted(p_sale uuid, p_counted boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v_seller uuid;
begin
  if public.my_staff_role() is distinct from 'owner' then
    raise exception 'Satışı sayma yetkisi yalnızca kurucuda';
  end if;

  update public.sales
     set counted = p_counted,
         flag_reason = case when p_counted then null else coalesce(flag_reason, 'yetkili kararı') end
   where id = p_sale
  returning seller_id into v_seller;

  if v_seller is null then raise exception 'Satış bulunamadı'; end if;
  perform public.recalc_sales_count(v_seller);
end; $$;
grant execute on function public.admin_set_sale_counted(uuid, boolean) to authenticated;

-- ---------- 6) ONAYLI SATICI ONAYI: tablo üzerinden de kilitli ----------
create or replace function public.guard_application_owner_approve()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;
  if new.status = 'approved' and coalesce(old.status, '') <> 'approved' then
    if public.my_staff_role() is distinct from 'owner' then
      raise exception 'Onaylı satıcı onayı yalnızca kurucuya açık';
    end if;
  end if;
  return new;
end; $$;

drop trigger if exists seller_applications_owner_approve on public.seller_applications;
create trigger seller_applications_owner_approve
before update on public.seller_applications
for each row execute function public.guard_application_owner_approve();

-- ---------- 7) ÖNE ÇIKARMA TALEBİ ONAYI: tablo üzerinden de kilitli ----------
create or replace function public.guard_featured_owner_approve()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;
  if new.status = 'approved' and coalesce(old.status, '') <> 'approved' then
    if public.my_staff_role() is distinct from 'owner' then
      raise exception 'Öne çıkarma onayı yalnızca kurucuya açık';
    end if;
  end if;
  return new;
end; $$;

drop trigger if exists featured_requests_owner_approve on public.featured_requests;
create trigger featured_requests_owner_approve
before update on public.featured_requests
for each row execute function public.guard_featured_owner_approve();

-- ---------- 8) featured_until'i sadece kurucu ileri alabilir ----------
create or replace function public.guard_listing_featured()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return new; end if;
  if new.featured_until is distinct from old.featured_until then
    if new.featured_until is not null and new.featured_until > coalesce(old.featured_until, now()) then
      if public.my_staff_role() is distinct from 'owner' then
        raise exception 'Öne çıkarma yalnızca kurucuya açık';
      end if;
    end if;
  end if;
  return new;
end; $$;

drop trigger if exists listings_owner_featured on public.listings;
create trigger listings_owner_featured
before update on public.listings
for each row execute function public.guard_listing_featured();

notify pgrst, 'reload schema';
