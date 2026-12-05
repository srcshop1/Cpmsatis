-- =====================================================================
--  TalkBot — giriş düzeltmesi (v2)
--  "Database error querying schema" hatası: elle eklenen auth.users
--  kaydında token alanları NULL kalıyor ve identity kaydı eksik oluyor.
--  Bu dosya: tam kayıt + identity + onarım fonksiyonu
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
  v_email text;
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
  v_email := 'talkbot.' || v_uid::text || '@cpmsatis.local';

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
    raw_app_meta_data, raw_user_meta_data,
    confirmation_token, recovery_token,
    email_change_token_new, email_change, email_change_token_current,
    phone_change, phone_change_token, reauthentication_token,
    is_sso_user, is_anonymous
  ) values (
    v_uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
    v_email, coalesce(v_hash, 'talkbot-no-login-' || v_uid::text),
    now(), now(), now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    jsonb_build_object('username', v_name, 'display_name', v_name),
    '', '', '', '', '', '', '', '',
    false, false
  ) on conflict (id) do nothing;

  -- şifreyle giriş için identity kaydı şart
  insert into auth.identities (
    id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at
  ) values (
    gen_random_uuid(), v_uid, v_uid::text,
    jsonb_build_object('sub', v_uid::text, 'email', v_email, 'email_verified', true),
    'email', now(), now(), now()
  ) on conflict do nothing;

  insert into public.profiles (id, username, email, bio, is_bot, rating, review_count, sales_count, hidden_from_panel)
  values (v_uid, v_name, null, null, false, 0, 0, 0, false)
  on conflict (id) do nothing;

  insert into public.talkbot_accounts (id, username) values (v_uid, v_name)
  on conflict do nothing;

  return jsonb_build_object('ok', true, 'username', v_name, 'id', v_uid,
                            'login', v_hash is not null);
end; $$;
grant execute on function public.talkbot_create(text) to authenticated;

-- Eski hesapları onar (NULL token alanları + eksik identity)
create or replace function public.talkbot_repair(p_name text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_id uuid;
  v_email text;
begin
  if not public.is_owner() then
    return jsonb_build_object('ok', false, 'error', 'Bu komut yalnızca kurucuya açık.');
  end if;

  select id into v_id from public.talkbot_accounts
   where lower(username) = lower(btrim(coalesce(p_name, '')));
  if v_id is null then
    return jsonb_build_object('ok', false, 'error', 'TalkBot ile oluşturulmuş böyle bir hesap yok.');
  end if;

  select email into v_email from auth.users where id = v_id;

  update auth.users
     set confirmation_token = coalesce(confirmation_token, ''),
         recovery_token = coalesce(recovery_token, ''),
         email_change_token_new = coalesce(email_change_token_new, ''),
         email_change = coalesce(email_change, ''),
         email_change_token_current = coalesce(email_change_token_current, ''),
         phone_change = coalesce(phone_change, ''),
         phone_change_token = coalesce(phone_change_token, ''),
         reauthentication_token = coalesce(reauthentication_token, ''),
         is_sso_user = coalesce(is_sso_user, false),
         is_anonymous = coalesce(is_anonymous, false),
         email_confirmed_at = coalesce(email_confirmed_at, now())
   where id = v_id;

  insert into auth.identities (
    id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at
  )
  select gen_random_uuid(), v_id, v_id::text,
         jsonb_build_object('sub', v_id::text, 'email', coalesce(v_email, ''), 'email_verified', true),
         'email', now(), now(), now()
  where not exists (
    select 1 from auth.identities i where i.user_id = v_id and i.provider = 'email'
  );

  return jsonb_build_object('ok', true, 'email', v_email);
end; $$;
grant execute on function public.talkbot_repair(text) to authenticated;

create or replace function public.talkbot_credentials(p_name text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_id uuid;
  v_pw text;
  v_has_hash boolean;
  v_email text;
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
  select email into v_email from auth.users where id = v_id;

  select exists (select 1 from auth.users u
                  where u.id = v_id and u.encrypted_password like '$2%') into v_has_hash;

  return jsonb_build_object(
    'ok', true,
    'email', coalesce(v_email, 'talkbot.' || v_id::text || '@cpmsatis.local'),
    'password', v_pw,
    'login', coalesce(v_has_hash, false)
  );
end; $$;
grant execute on function public.talkbot_credentials(text) to authenticated;

notify pgrst, 'reload schema';
