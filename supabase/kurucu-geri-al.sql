-- =====================================================================
--  KURUCU ROLÜNÜ GERİ AL + KORUMA
--  1) Yanlışlıkla moderatöre düşen hesabı tekrar KURUCU yapar.
--  2) Kurucunun kendi rolünü düşürmesini ve son kurucunun silinmesini engeller.
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

-- ---------- 1) KURUCUYU GERİ VER ----------
do $$
declare
  v_id uuid;
  v_name text;
begin
  -- Önce kullanıcı adı, sonra e-posta ile bul
  select id, username into v_id, v_name
    from public.profiles
   where lower(username) = lower('SrcShop')
   limit 1;

  if v_id is null then
    select id, username into v_id, v_name
      from public.profiles
     where id in (select id from auth.users where lower(email) = lower('srcuveys@gmail.com'))
     limit 1;
  end if;

  if v_id is null then
    raise exception 'Hesap bulunamadı: kullanıcı adı SrcShop veya e-posta srcuveys@gmail.com';
  end if;

  insert into public.user_roles (user_id, role)
  values (v_id, 'owner')
  on conflict (user_id) do update set role = 'owner';

  update public.profiles set staff_tag = 'owner' where id = v_id;

  raise notice 'Kurucu rolü geri verildi: @% (%)', v_name, v_id;
end $$;

-- ---------- 2) ROL VERME: kendini düşürmeyi engelle ----------
create or replace function public.admin_set_role(p_user uuid, p_role text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_current text;
  v_owners integer;
begin
  if public.my_staff_role() <> 'owner' then raise exception 'Sadece kurucu rol verebilir'; end if;
  if p_role not in ('owner','moderator') then raise exception 'Geçersiz rol'; end if;

  select role into v_current from public.user_roles where user_id = p_user;

  if p_user = auth.uid() and p_role <> 'owner' then
    raise exception 'Kendi kurucu rolünü kaldıramazsın';
  end if;

  if coalesce(v_current, '') = 'owner' and p_role <> 'owner' then
    select count(*) into v_owners from public.user_roles where role = 'owner';
    if v_owners <= 1 then
      raise exception 'Sitede tek kurucu var; önce başka bir kurucuyu ata';
    end if;
  end if;

  insert into public.user_roles (user_id, role, granted_by)
  values (p_user, p_role, auth.uid())
  on conflict (user_id) do update set role = p_role;

  update public.profiles set staff_tag = p_role where id = p_user;
end; $$;
grant execute on function public.admin_set_role(uuid, text) to authenticated;

-- ---------- 3) ROL KALDIRMA: son kurucu korunur ----------
create or replace function public.admin_remove_role(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_current text;
  v_owners integer;
begin
  if public.my_staff_role() <> 'owner' then raise exception 'Sadece kurucu yapabilir'; end if;
  if p_user = auth.uid() then raise exception 'Kendi rolünü kaldıramazsın'; end if;

  select role into v_current from public.user_roles where user_id = p_user;

  if coalesce(v_current, '') = 'owner' then
    select count(*) into v_owners from public.user_roles where role = 'owner';
    if v_owners <= 1 then
      raise exception 'Sitede tek kurucu var; kurucu rolü kaldırılamaz';
    end if;
  end if;

  delete from public.user_roles where user_id = p_user;
  update public.profiles set staff_tag = null where id = p_user;
end; $$;
grant execute on function public.admin_remove_role(uuid) to authenticated;

-- ---------- 4) KONTROL ----------
select p.id, p.username, p.staff_tag, ur.role
  from public.profiles p
  left join public.user_roles ur on ur.user_id = p.id
 where ur.role = 'owner'
    or p.staff_tag in ('owner','moderator')
 order by ur.role desc nulls last;
