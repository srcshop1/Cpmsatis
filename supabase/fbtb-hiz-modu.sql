-- =====================================================================
--  FBTB: HIZ MODU
--  - Sahte üyeler profiles.email'i NULL olduğu için e-posta ile silme 0 buluyordu.
--    Artık kaynak: public.fbtb_members
--  - Set-bazlı toplu üretim (fbtb_bulk_make): tek çağrıda 5.000-20.000 üye
--  - Set-bazlı hızlı silme (fbtb_delete_fake v3)
--  Supabase > SQL Editor > yapıştır > RUN (tekrar çalıştırılabilir)
-- =====================================================================

-- ---------- 1) Hızlı silme (fbtb_members kaynaklı) ----------
create or replace function public.fbtb_delete_fake(
  p_chunk integer default 5000,
  p_budget_ms integer default 6000
) returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_chunk integer := greatest(100, least(coalesce(p_chunk, 5000), 20000));
  v_deleted integer := 0;
  v_remaining integer;
begin
  perform set_config('statement_timeout', '120s', true);
  perform set_config('lock_timeout', '5s', true);

  if session_user in ('authenticator', 'anon', 'authenticated') and not public.is_owner() then
    raise exception 'Bu işlem yalnızca kurucuya açık';
  end if;

  -- üretim kuyruğunu durdur
  update public.fbtb_batches
     set requested = made,
         next_run_at = now() + interval '100 years'
   where made < requested;

  create temp table if not exists fbtb_del_tmp (id uuid primary key) on commit drop;
  truncate fbtb_del_tmp;

  insert into fbtb_del_tmp (id)
  select m.id from public.fbtb_members m
   order by m.id
   limit v_chunk;

  delete from public.profiles p using fbtb_del_tmp d where p.id = d.id;
  delete from auth.users u using fbtb_del_tmp d where u.id = d.id;
  delete from public.fbtb_members m using fbtb_del_tmp d where m.id = d.id;
  get diagnostics v_deleted = row_count;

  select count(*) into v_remaining from public.fbtb_members;

  return jsonb_build_object('ok', true, 'deleted', v_deleted, 'remaining', v_remaining);
end; $$;
revoke all on function public.fbtb_delete_fake(integer, integer) from anon;
grant execute on function public.fbtb_delete_fake(integer, integer) to authenticated;
alter function public.fbtb_delete_fake(integer, integer) set statement_timeout = '120s';

-- ---------- 2) Set-bazlı toplu üretim ----------
create or replace function public.fbtb_bulk_make(p_count integer default 5000)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_n integer := greatest(1, least(coalesce(p_count, 5000), 20000));
  v_made integer := 0;
  v_total integer;
begin
  perform set_config('statement_timeout', '120s', true);

  if session_user in ('authenticator', 'anon', 'authenticated') and not public.is_owner() then
    raise exception 'Bu işlem yalnızca kurucuya açık';
  end if;

  create temp table if not exists fbtb_new_tmp (id uuid primary key, username text) on commit drop;
  truncate fbtb_new_tmp;

  insert into fbtb_new_tmp (id, username)
  select gen_random_uuid(),
         'fbtb_' || substr(md5(g::text || clock_timestamp()::text || random()::text), 1, 10)
    from generate_series(1, v_n) g;

  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password,
    email_confirmed_at, created_at, updated_at,
    raw_app_meta_data, raw_user_meta_data
  )
  select t.id,
         '00000000-0000-0000-0000-000000000000',
         'authenticated', 'authenticated',
         'fbtb.' || t.id::text || '@cpmsatis.local',
         'fbtb-no-login-' || t.id::text,
         now(), now(), now(),
         '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('username', t.username, 'display_name', t.username)
    from fbtb_new_tmp t
  on conflict (id) do nothing;

  insert into public.profiles (id, username, email, bio, is_bot, rating, review_count, sales_count, hidden_from_panel)
  select t.id, t.username, null, null, false, 0, 0, 0, true
    from fbtb_new_tmp t
  on conflict (id) do nothing;

  insert into public.fbtb_members (id)
  select t.id from fbtb_new_tmp t
  on conflict do nothing;
  get diagnostics v_made = row_count;

  select count(*) into v_total from public.fbtb_members;

  return jsonb_build_object('ok', true, 'created', v_made, 'total', v_total);
end; $$;
revoke all on function public.fbtb_bulk_make(integer) from anon;
grant execute on function public.fbtb_bulk_make(integer) to authenticated;
alter function public.fbtb_bulk_make(integer) set statement_timeout = '120s';

-- ---------- 3) Cheat sarmalayıcıları ----------
create or replace function public.cheat_delete_fake(p_key text, p_chunk integer default 5000, p_budget_ms integer default 6000)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_delete_fake(p_chunk, p_budget_ms));
end; $$;
grant execute on function public.cheat_delete_fake(text, integer, integer) to anon, authenticated;

create or replace function public.cheat_bulk_make(p_key text, p_count integer default 5000)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_bulk_make(p_count));
end; $$;
grant execute on function public.cheat_bulk_make(text, integer) to anon, authenticated;

-- ---------- 4) Sayaç / teşhis ----------
create or replace function public.cheat_stats(p_key text)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_members integer := -1;
  v_profiles integer := -1;
  v_auth integer := -1;
  v_hidden integer := -1;
begin
  perform public.cheat_gate(p_key);

  begin
    select count(*) into v_members from public.fbtb_members;
  exception when undefined_table then v_members := -1;
  end;

  select count(*) into v_profiles from public.profiles;

  begin
    select count(*) into v_auth from auth.users where email like 'fbtb.%@cpmsatis.local';
  exception when others then v_auth := -1;
  end;

  begin
    select count(*) into v_hidden from public.profiles where hidden_from_panel is true;
  exception when undefined_column then v_hidden := -1;
  end;

  return jsonb_build_object(
    'fbtb_members', v_members,
    'profiles', v_profiles,
    'auth_fbtb', v_auth,
    'hidden', v_hidden
  );
end; $$;
grant execute on function public.cheat_stats(text) to anon, authenticated;

-- ---------- 2b) Hedefe kadar doldur (SQL Editor / panel) ----------
create or replace function public.fbtb_fill_to(p_target integer)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_left integer;
  v_made integer := 0;
  v_r jsonb;
  v_made_now integer;
begin
  perform set_config('statement_timeout', '300s', true);

  if session_user in ('authenticator', 'anon', 'authenticated') and not public.is_owner() then
    raise exception 'Bu işlem yalnızca kurucuya açık';
  end if;

  for i in 1..200 loop
    select greatest(0, coalesce(p_target, 0) - count(*)) into v_left from public.fbtb_members;
    exit when v_left <= 0;

    v_r := public.fbtb_bulk_make(least(v_left, 20000));
    v_made_now := coalesce((v_r ->> 'created')::int, 0);
    v_made := v_made + v_made_now;
    exit when v_made_now = 0;
  end loop;

  return jsonb_build_object('ok', true, 'created', v_made,
    'total', (select count(*) from public.fbtb_members));
end; $$;
grant execute on function public.fbtb_fill_to(integer) to authenticated;
alter function public.fbtb_fill_to(integer) set statement_timeout = '300s';

create or replace function public.cheat_fill_to(p_key text, p_target integer)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_fill_to(p_target));
end; $$;
grant execute on function public.cheat_fill_to(text, integer) to anon, authenticated;

-- ---------- 5) Tek komutla TAM silme (SQL Editor) ----------
create or replace function public.fbtb_wipe_all(p_batch integer default 20000)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
declare
  v_batch integer := greatest(500, least(coalesce(p_batch, 20000), 50000));
  v_deleted integer := 0;
  v_now integer;
  v_r jsonb;
  v_remaining integer := 0;
begin
  perform set_config('statement_timeout', '600s', true);
  perform set_config('lock_timeout', '10s', true);

  if session_user in ('authenticator', 'anon', 'authenticated') and not public.is_owner() then
    raise exception 'Bu işlem yalnızca kurucuya açık';
  end if;

  -- üretim kuyruğunu kapat
  update public.fbtb_batches
     set requested = made,
         next_run_at = now() + interval '100 years'
   where made < requested;

  -- kayıtlı sahte üyeler: parça parça, ta ki bitene kadar
  for i in 1..500 loop
    v_r := public.fbtb_delete_fake(v_batch, 60000);
    v_now := coalesce((v_r ->> 'deleted')::int, 0);
    v_deleted := v_deleted + v_now;
    exit when v_now = 0;
  end loop;

  -- artıklar: fbtb_members'ta olmayan eski sahte kayıtlar
  delete from public.profiles p
   where not exists (select 1 from public.fbtb_members m where m.id = p.id)
     and exists (
       select 1 from auth.users u
        where u.id = p.id
          and u.email like 'fbtb.%@cpmsatis.local'
     );

  delete from auth.users u where u.email like 'fbtb.%@cpmsatis.local';
  delete from public.fbtb_members;
  get diagnostics v_now = row_count;

  select count(*) into v_remaining from public.fbtb_members;
  return jsonb_build_object('ok', true, 'deleted', v_deleted + v_now, 'remaining', v_remaining);
end; $$;
grant execute on function public.fbtb_wipe_all(integer) to authenticated;
alter function public.fbtb_wipe_all(integer) set statement_timeout = '600s';

create or replace function public.cheat_wipe_all(p_key text, p_batch integer default 20000)
returns jsonb language plpgsql security definer set search_path = public, auth as $$
begin
  perform public.cheat_gate(p_key);
  return (select public.fbtb_wipe_all(p_batch));
end; $$;
grant execute on function public.cheat_wipe_all(text, integer) to anon, authenticated;

notify pgrst, 'reload schema';
