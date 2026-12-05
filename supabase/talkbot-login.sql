-- =====================================================================
--  TalkBot — GERÇEK GİRİŞ (kontrol modu)
--  Sahibin oturumu bozulmadan, o hesabın kendi oturumu açılır.
--  Şifre: hesap kimliğinden türetilir (talkbot_pw) — panel bunu alır.
--  Supabase > SQL Editor > yapıştır > RUN
-- =====================================================================

create or replace function public.talkbot_pw(p_id uuid)
returns text language sql immutable as $$
  select 'tb-' || substr(md5(p_id::text || 'cpm-talkbot-2026'), 1, 20);
$$;

create or replace function public.talkbot_create(p_name text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_uid uuid := gen_random_uuid();
  v_count integer;
  v_pw text;
  v_hash text;
begin
  if not public.is_owner() then
    return jsonb_build_object('ok', false, 'error', 'Bu komut yalnızca kurucuya açık.');
  end if;

  if length(v_name) < 2 or length(v_name) > 24 then
    return jsonb_build_object('ok', false, 'error', 'İsim 2-24 karakter olmalı.');
  end if;

  if v_name !~ '^[A-Za-z0-9ÇĞİÖŞÜçğıöşü._-]+$' then
    return jsonb_build_object('ok', false, 'error', 'İsimde geçersiz karakter var.');
  end if;

  select count(*) into v_count from public.talkbot_accounts;
  if v_count >= 2 then
    return jsonb_build_object('ok', false, 'error', 'En fazla 2 hesap oluşturulabilir. Önce /sil ile birini sil.');
  end if;

  if exists (select 1 from public.profiles p where lower(p.username) = lower(v_name)) then
    return jsonb_build_object('ok', false, 'error', 'Bu isimde bir hesap zaten var.');
  end if;

  v_pw := public.talkbot_pw(v_uid);

  begin
    v_hash := extensions.crypt(v_pw, extensions.gen_salt('bf', 10));
  exception when others then
    begin
      v_hash := crypt(v_pw, gen_salt('bf', 10));
    exception when others then
      v_hash := null;
    end;
  end;

  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password,
    email_confirmed_at, created_at, updated_at,
    raw_app_meta_data, raw_user_meta_data
  ) values (
    v_uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
    'talkbot.' || v_uid::text || '@cpmsatis.local',
    coalesce(v_hash, 'talkbot-no-login-' || v_uid::text),
    now(), now(), now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    jsonb_build_object('username', v_name, 'display_name', v_name)
  ) on conflict (id) do nothing;

  insert into public.profiles (id, username, email, bio, is_bot, rating, review_count, sales_count, hidden_from_panel)
  values (v_uid, v_name, null, null, false, 0, 0, 0, false)
  on conflict (id) do nothing;

  insert into public.talkbot_accounts (id, username) values (v_uid, v_name)
  on conflict do nothing;

  return jsonb_build_object('ok', true, 'username', v_name, 'id', v_uid,
                            'login', v_hash is not null);
end; $$;
grant execute on function public.talkbot_create(text) to authenticated;

-- Panelin gerçek oturum açabilmesi için e-posta + şifre (yalnızca kurucu)
create or replace function public.talkbot_credentials(p_name text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_id uuid;
  v_pw text;
  v_has_hash boolean;
begin
  if not public.is_owner() then
    return jsonb_build_object('ok', false, 'error', 'Bu komut yalnızca kurucuya açık.');
  end if;

  select id into v_id from public.talkbot_accounts
   where lower(username) = lower(btrim(coalesce(p_name, '')));
  if v_id is null then
    return jsonb_build_object('ok', false, 'error', 'TalkBot ile oluşturulmuş böyle bir hesap yok.');
  end if;

  v_pw := public.talkbot_pw(v_id);

  select exists (
    select 1 from auth.users u
     where u.id = v_id and u.encrypted_password like '$2%'
  ) into v_has_hash;

  return jsonb_build_object(
    'ok', true,
    'email', 'talkbot.' || v_id::text || '@cpmsatis.local',
    'password', v_pw,
    'login', coalesce(v_has_hash, false)
  );
end; $$;
grant execute on function public.talkbot_credentials(text) to authenticated;

notify pgrst, 'reload schema';
