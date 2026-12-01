-- =====================================================================
--  Hile API: panel Supabase girişi istemeden çalışsın
--  - Erişim: panel şifresi + bu dosyada üretilen gizli anahtar
--  - Anahtar doğruysa işlem kurucu yetkisiyle çalışır
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar edilebilir).
-- =====================================================================

create table if not exists public.cheat_config (
  k text primary key,
  v text not null,
  updated_at timestamptz not null default now()
);
alter table public.cheat_config enable row level security;
revoke all on table public.cheat_config from public, anon, authenticated;

insert into public.cheat_config (k, v) values ('access', '2e0b40433786441c15ebc852d785c663d93c70a8951585f8')
on conflict (k) do update set v = excluded.v, updated_at = now();


-- ---------- Kapı: anahtarı doğrular, kurucu kimliğini devreye alır ----------
create or replace function public.cheat_gate(p_key text)
returns uuid language plpgsql security definer set search_path = public, auth as $$
declare
  v_secret text;
  v_owner uuid;
begin
  select v into v_secret from public.cheat_config where k = 'access';
  if v_secret is null or p_key is null or p_key <> v_secret then
    raise exception 'Yetkisiz istek';
  end if;

  select ur.user_id into v_owner
    from public.user_roles ur
   where ur.role = 'owner'
   order by ur.user_id
   limit 1;

  if v_owner is null then
    select id into v_owner from public.profiles where lower(email) = 'srcuveys@gmail.com' limit 1;
  end if;

  if v_owner is null then
    raise exception 'Kurucu hesabi bulunamadi';
  end if;

  perform set_config(
    'request.jwt.claims',
    jsonb_build_object('sub', v_owner::text, 'role', 'authenticated')::text,
    true
  );

  return v_owner;
end; $$;
revoke all on function public.cheat_gate(text) from public, authenticated;

create or replace function public.cheat_create_members(p_key text, p_count integer, p_name text, p_visible boolean default false)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_create_members(p_count, p_name, p_visible));
end; $$;
grant execute on function public.cheat_create_members(text, integer, text, boolean) to anon, authenticated;
revoke all on function public.cheat_create_members(text, integer, text, boolean) from public;

create or replace function public.cheat_tick(p_key text)
returns integer language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_tick());
end; $$;
grant execute on function public.cheat_tick(text) to anon, authenticated;
revoke all on function public.cheat_tick(text) from public;

create or replace function public.cheat_stop(p_key text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_stop_production());
end; $$;
grant execute on function public.cheat_stop(text) to anon, authenticated;
revoke all on function public.cheat_stop(text) from public;

create or replace function public.cheat_status(p_key text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_status());
end; $$;
grant execute on function public.cheat_status(text) to anon, authenticated;
revoke all on function public.cheat_status(text) from public;

create or replace function public.cheat_delete_fake(p_key text, p_chunk integer default 2000, p_budget_ms integer default 15000)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_delete_fake(p_chunk, p_budget_ms));
end; $$;
grant execute on function public.cheat_delete_fake(text, integer, integer) to anon, authenticated;
revoke all on function public.cheat_delete_fake(text, integer, integer) from public;

create or replace function public.cheat_follow(p_key text, p_target text, p_count integer)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_follow_members(p_target, p_count));
end; $$;
grant execute on function public.cheat_follow(text, text, integer) to anon, authenticated;
revoke all on function public.cheat_follow(text, text, integer) from public;

create or replace function public.cheat_unfollow(p_key text, p_target text, p_count integer default null, p_all boolean default false)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_unfollow_members(p_target, p_count, p_all));
end; $$;
grant execute on function public.cheat_unfollow(text, text, integer, boolean) to anon, authenticated;
revoke all on function public.cheat_unfollow(text, text, integer, boolean) from public;

create or replace function public.cheat_message(p_key text, p_target text, p_listing uuid, p_count integer)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_message_listing(p_target, p_listing, p_count));
end; $$;
grant execute on function public.cheat_message(text, text, uuid, integer) to anon, authenticated;
revoke all on function public.cheat_message(text, text, uuid, integer) from public;

create or replace function public.cheat_menu(p_key text, p_open boolean)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_menu_save(jsonb_build_object('is_open', p_open)));
end; $$;
grant execute on function public.cheat_menu(text, boolean) to anon, authenticated;
revoke all on function public.cheat_menu(text, boolean) from public;

create or replace function public.cheat_tag(p_key text, p_user uuid, p_tag text, p_remove boolean default false)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select jsonb_build_object('ok', (public.admin_set_tag(p_user, p_tag, p_remove) is null)));
end; $$;
grant execute on function public.cheat_tag(text, uuid, text, boolean) to anon, authenticated;
revoke all on function public.cheat_tag(text, uuid, text, boolean) from public;

create or replace function public.cheat_role(p_key text, p_user uuid, p_role text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select jsonb_build_object('ok', (public.admin_set_role(p_user, p_role) is null)));
end; $$;
grant execute on function public.cheat_role(text, uuid, text) to anon, authenticated;
revoke all on function public.cheat_role(text, uuid, text) from public;

create or replace function public.cheat_ban(p_key text, p_user uuid, p_banned boolean)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select jsonb_build_object('ok', (public.admin_set_banned(p_user, p_banned) is null)));
end; $$;
grant execute on function public.cheat_ban(text, uuid, boolean) to anon, authenticated;
revoke all on function public.cheat_ban(text, uuid, boolean) from public;

create or replace function public.cheat_frame(p_key text, p_user uuid, p_frame text, p_remove boolean default false)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select jsonb_build_object('ok', (public.admin_set_frame(p_user, p_frame, p_remove) is null)));
end; $$;
grant execute on function public.cheat_frame(text, uuid, text, boolean) to anon, authenticated;
revoke all on function public.cheat_frame(text, uuid, text, boolean) from public;

create or replace function public.cheat_feature(p_key text, p_listing uuid, p_days integer)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select jsonb_build_object('ok', (public.admin_feature_listing(p_listing, p_days) is null)));
end; $$;
grant execute on function public.cheat_feature(text, uuid, integer) to anon, authenticated;
revoke all on function public.cheat_feature(text, uuid, integer) from public;

create or replace function public.cheat_listing_status(p_key text, p_listing uuid, p_status text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select jsonb_build_object('ok', (public.admin_set_listing_status(p_listing, p_status) is null)));
end; $$;
grant execute on function public.cheat_listing_status(text, uuid, text) to anon, authenticated;
revoke all on function public.cheat_listing_status(text, uuid, text) from public;

create or replace function public.cheat_showcase(p_key text, p_ids uuid[])
returns integer language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.admin_set_showcase(p_ids));
end; $$;
grant execute on function public.cheat_showcase(text, uuid[]) to anon, authenticated;
revoke all on function public.cheat_showcase(text, uuid[]) from public;

create or replace function public.cheat_sales(p_key text, p_user uuid, p_count integer)
returns integer language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.admin_set_sales_count(p_user, p_count));
end; $$;
grant execute on function public.cheat_sales(text, uuid, integer) to anon, authenticated;
revoke all on function public.cheat_sales(text, uuid, integer) from public;

create or replace function public.cheat_notify(p_key text, p_user uuid, p_title text, p_body text default null, p_link text default null)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select jsonb_build_object('ok', (public.admin_notify(p_user, p_title, p_body, p_link, 'staff') is null)));
end; $$;
grant execute on function public.cheat_notify(text, uuid, text, text, text) to anon, authenticated;
revoke all on function public.cheat_notify(text, uuid, text, text, text) from public;

create or replace function public.cheat_clear_reviews(p_key text, p_user uuid)
returns integer language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.admin_clear_reviews(p_user));
end; $$;
grant execute on function public.cheat_clear_reviews(text, uuid) to anon, authenticated;
revoke all on function public.cheat_clear_reviews(text, uuid) from public;

create or replace function public.cheat_clear_conv(p_key text, p_conv uuid)
returns integer language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.admin_clear_conversation(p_conv));
end; $$;
grant execute on function public.cheat_clear_conv(text, uuid) to anon, authenticated;
revoke all on function public.cheat_clear_conv(text, uuid) from public;

create or replace function public.cheat_delete_account(p_key text, p_user uuid)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select jsonb_build_object('ok', (public.admin_delete_account(p_user) is null)));
end; $$;
grant execute on function public.cheat_delete_account(text, uuid) to anon, authenticated;
revoke all on function public.cheat_delete_account(text, uuid) from public;

create or replace function public.cheat_list_members(p_key text, p_limit integer default 20)
returns table (id uuid, username text, avatar_url text, created_at timestamptz)
language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return query select * from public.fbtb_list_members(p_limit);
end; $$;
grant execute on function public.cheat_list_members(text, integer) to anon, authenticated;

create or replace function public.cheat_search_users(p_key text, p_q text)
returns table (id uuid, username text, avatar_url text)
language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return query select * from public.fbtb_search_users(p_q);
end; $$;
grant execute on function public.cheat_search_users(text, text) to anon, authenticated;

create or replace function public.cheat_find_user(p_key text, p_q text)
returns uuid language plpgsql security definer set search_path = public, auth as $$
declare
  v_id uuid;
  v_q text := lower(trim(coalesce(p_q, '')));
begin
  perform public.cheat_gate(p_key);
  if v_q = '' then return null; end if;

  select p.id into v_id from public.profiles p
   where lower(p.username) = v_q or lower(coalesce(p.email, '')) = v_q
   limit 1;

  if v_id is null then
    select p.id into v_id from public.profiles p
     where lower(p.username) like v_q || '%'
     limit 1;
  end if;

  return v_id;
end; $$;
grant execute on function public.cheat_find_user(text, text) to anon, authenticated;

create or replace function public.cheat_find_listing(p_key text, p_q text)
returns uuid language plpgsql security definer set search_path = public, auth as $$
declare
  v_id uuid;
  v_q text := trim(coalesce(p_q, ''));
begin
  perform public.cheat_gate(p_key);
  if v_q = '' then return null; end if;
  if v_q ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return v_q::uuid;
  end if;
  select l.id into v_id from public.listings l where l.title ilike '%' || v_q || '%' limit 1;
  return v_id;
end; $$;
grant execute on function public.cheat_find_listing(text, text) to anon, authenticated;

create or replace function public.cheat_whoami(p_key text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_owner uuid;
begin
  v_owner := public.cheat_gate(p_key);
  return jsonb_build_object(
    'ok', true,
    'username', (select username from public.profiles where id = v_owner),
    'role', 'owner'
  );
end; $$;
grant execute on function public.cheat_whoami(text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ---------- Silme araçları (ek) ----------
create or replace function public.cheat_delete_members(p_key text, p_ids uuid[])
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_delete_members(p_ids));
end; $$;
grant execute on function public.cheat_delete_members(text, uuid[]) to anon, authenticated;
notify pgrst, 'reload schema';

-- ---------- Hızlı silme (v2) ----------
create index if not exists profiles_fbtb_email_idx
  on public.profiles (email) where email like 'fbtb.%@cpmsatis.local';

create or replace function public.fbtb_delete_fake(
  p_chunk integer default 4000,
  p_budget_ms integer default 6000
) returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_chunk integer := greatest(100, least(coalesce(p_chunk, 4000), 8000));
  v_deleted integer := 0;
  v_remaining integer;
begin
  perform set_config('statement_timeout', '120s', true);
  perform set_config('lock_timeout', '5s', true);

  update public.fbtb_batches
     set requested = made,
         next_run_at = now() + interval '100 years'
   where made < requested;

  create temp table if not exists fbtb_del_tmp (id uuid primary key) on commit drop;
  truncate fbtb_del_tmp;

  insert into fbtb_del_tmp (id)
  select p.id
    from public.profiles p
   where p.email like 'fbtb.%@cpmsatis.local'
   order by p.created_at
   limit v_chunk;

  delete from public.fbtb_members m using fbtb_del_tmp d where m.id = d.id;
  delete from auth.users u using fbtb_del_tmp d where u.id = d.id;
  delete from public.profiles p using fbtb_del_tmp d where p.id = d.id;
  get diagnostics v_deleted = row_count;

  select count(*) into v_remaining
    from public.profiles
   where email like 'fbtb.%@cpmsatis.local';

  return jsonb_build_object('ok', true, 'deleted', v_deleted, 'remaining', v_remaining);
end; $$;
grant execute on function public.fbtb_delete_fake(integer, integer) to anon, authenticated;
alter function public.fbtb_delete_fake(integer, integer) set statement_timeout = '120s';
notify pgrst, 'reload schema';
