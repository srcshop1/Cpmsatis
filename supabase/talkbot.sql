-- =====================================================================
--  TalkBot — sadece kurucu (owner)
--  /olustur ISIM   -> en fazla 2 hesap
--  /sil ISIM
--  /kontrol        -> o hesabın CPMSatis görünümü (gerçek veri)
--  Supabase > SQL Editor > yapıştır > RUN (tekrar çalıştırılabilir)
-- =====================================================================

create table if not exists public.talkbot_accounts (
  id uuid primary key,
  username text not null,
  created_at timestamptz not null default now()
);
create unique index if not exists talkbot_accounts_name_idx
  on public.talkbot_accounts (lower(username));
alter table public.talkbot_accounts enable row level security;

-- ---------- 1) Hesap oluştur ----------
create or replace function public.talkbot_create(p_name text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_uid uuid := gen_random_uuid();
  v_count integer;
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

  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password,
    email_confirmed_at, created_at, updated_at,
    raw_app_meta_data, raw_user_meta_data
  ) values (
    v_uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
    'talkbot.' || v_uid::text || '@cpmsatis.local',
    'talkbot-no-login-' || v_uid::text,
    now(), now(), now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    jsonb_build_object('username', v_name, 'display_name', v_name)
  ) on conflict (id) do nothing;

  insert into public.profiles (id, username, email, bio, is_bot, rating, review_count, sales_count, hidden_from_panel)
  values (v_uid, v_name, null, null, false, 0, 0, 0, false)
  on conflict (id) do nothing;

  insert into public.talkbot_accounts (id, username) values (v_uid, v_name)
  on conflict do nothing;

  return jsonb_build_object('ok', true, 'username', v_name, 'id', v_uid);
end; $$;
grant execute on function public.talkbot_create(text) to authenticated;

-- ---------- 2) Hesap sil ----------
create or replace function public.talkbot_delete(p_name text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_id uuid;
  v_name text := btrim(coalesce(p_name, ''));
begin
  if not public.is_owner() then
    return jsonb_build_object('ok', false, 'error', 'Bu komut yalnızca kurucuya açık.');
  end if;

  select id into v_id from public.talkbot_accounts where lower(username) = lower(v_name);
  if v_id is null then
    return jsonb_build_object('ok', false, 'error', 'TalkBot ile oluşturulmuş böyle bir hesap yok.');
  end if;

  delete from public.profiles where id = v_id;
  delete from auth.users where id = v_id;
  delete from public.talkbot_accounts where id = v_id;

  return jsonb_build_object('ok', true, 'username', v_name);
end; $$;
grant execute on function public.talkbot_delete(text) to authenticated;

-- ---------- 3) Liste ----------
create or replace function public.talkbot_list()
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  if not public.is_owner() then
    return jsonb_build_object('ok', false, 'error', 'Bu komut yalnızca kurucuya açık.');
  end if;

  return jsonb_build_object(
    'ok', true,
    'accounts', coalesce((
      select jsonb_agg(jsonb_build_object('username', username, 'created_at', created_at) order by created_at)
      from public.talkbot_accounts
    ), '[]'::jsonb)
  );
end; $$;
grant execute on function public.talkbot_list() to authenticated;

-- ---------- 4) Kontrol: o hesabın gerçek CPMSatis görünümü ----------
create or replace function public.talkbot_view(p_name text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_id uuid;
  v_profile jsonb;
  v_listings jsonb := '[]'::jsonb;
  v_roles jsonb := '[]'::jsonb;
  v_reviews integer := 0;
  v_lines integer := 0;
begin
  if not public.is_owner() then
    return jsonb_build_object('ok', false, 'error', 'Bu komut yalnızca kurucuya açık.');
  end if;

  select id into v_id from public.talkbot_accounts where lower(username) = lower(btrim(coalesce(p_name, '')));
  if v_id is null then
    return jsonb_build_object('ok', false, 'error', 'TalkBot ile oluşturulmuş böyle bir hesap yok.');
  end if;

  select jsonb_build_object(
           'id', p.id,
           'username', p.username,
           'bio', p.bio,
           'avatar_url', p.avatar_url,
           'rating', p.rating,
           'review_count', p.review_count,
           'sales_count', p.sales_count,
           'banned', p.banned,
           'verified_seller', p.verified_seller,
           'equipped_frame', p.equipped_frame,
           'created_at', p.created_at
         )
    into v_profile
    from public.profiles p
   where p.id = v_id;

  begin
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', l.id, 'title', l.title, 'price', l.price,
             'status', l.status, 'created_at', l.created_at
           ) order by l.created_at desc), '[]'::jsonb)
      into v_listings
      from (select * from public.listings where seller_id = v_id order by created_at desc limit 10) l;
  exception when others then v_listings := '[]'::jsonb;
  end;

  begin
    select count(*) into v_reviews from public.reviews where seller_id = v_id;
  exception when others then v_reviews := 0;
  end;

  begin
    select coalesce(jsonb_agg(role), '[]'::jsonb) into v_roles
      from public.user_roles where user_id = v_id;
  exception when others then v_roles := '[]'::jsonb;
  end;

  begin
    select count(*) into v_lines from public.messages where sender_id = v_id;
  exception when others then v_lines := 0;
  end;

  return jsonb_build_object(
    'ok', true,
    'profile', v_profile,
    'listings', v_listings,
    'reviews', v_reviews,
    'roles', v_roles,
    'messages', v_lines
  );
end; $$;
grant execute on function public.talkbot_view(text) to authenticated;

notify pgrst, 'reload schema';
