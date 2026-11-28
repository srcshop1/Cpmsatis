-- =====================================================================
--  ROZET DÜZELTMESİ
--  - Güvenilir / Hızlı Teslimat / Destekçi rozetleri artık kaydediliyor
--  - Onaylı Satıcı rozeti profille senkron
--  Supabase > SQL Editor'e yapıştırıp bir kez çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

-- ---------- 1) user_tags kısıtını 6 rozete genişlet ----------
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
