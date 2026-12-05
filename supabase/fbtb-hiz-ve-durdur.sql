-- =====================================================================
--  FBTB: daha hızlı üretim + üretimi durdur
--  - Her turda 5.000 üye (önceki 2.000)
--  - Üretimi durdur fonksiyonu
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

-- ---------- 1) Toplu üretim (tek cümle) ----------
create or replace function public.fbtb_bulk_members(
  p_base text,
  p_visible boolean,
  p_count integer
) returns integer language plpgsql security definer set search_path = public as $$
declare
  v_names text[] := array[
    'Ahmet','Mehmet','Mustafa','Ali','Hüseyin','Emre','Burak','Kerem','Yusuf','Mert',
    'Deniz','Kaan','Onur','Serkan','Berk','Ege','Barış','Tolga','Cem','Oğuz',
    'Ayşe','Fatma','Zeynep','Elif','Merve','Selin','Büşra','Ece','Derya','Gizem',
    'Sude','İrem','Ceren','Melis','Esra','Buse','Nazlı','Damla','Pınar','Şeyma'
  ];
  v_base text;
  v_start integer;
  v_n integer := greatest(1, least(coalesce(p_count, 0), 5000));
  v_ids uuid[];
  v_made integer := 0;
begin
  perform set_config('statement_timeout', '120s', true);

  v_base := nullif(trim(coalesce(p_base, '')), '');
  if v_base is null then
    v_base := v_names[1 + floor(random() * array_length(v_names, 1))::int];
  end if;

  v_base := regexp_replace(v_base, '\s+', '', 'g');
  v_base := regexp_replace(v_base, '[^0-9A-Za-zÇĞİÖŞÜçğıöşü]', '', 'g');
  if v_base = '' then v_base := 'Uye'; end if;
  v_base := left(v_base, 16);

  select coalesce(max(substring(p.username from char_length(v_base) + 1)::int), 0)
    into v_start
    from public.profiles p
   where lower(p.username) like lower(v_base) || '%'
     and substring(p.username from char_length(v_base) + 1) ~ '^[0-9]+$';

  with nums as (
    select g as num
      from generate_series(v_start + 1, v_start + v_n * 4) g
     where not exists (
       select 1 from public.profiles p
        where lower(p.username) = lower(v_base || g::text)
     )
     order by g
     limit v_n
  ), ids as (
    select num, gen_random_uuid() as uid, v_base || num::text as uname
      from nums
  ), ins as (
    insert into auth.users (
      id, instance_id, aud, role, email, encrypted_password,
      email_confirmed_at, created_at, updated_at,
      raw_app_meta_data, raw_user_meta_data
    )
    select uid,
           '00000000-0000-0000-0000-000000000000',
           'authenticated', 'authenticated',
           'fbtb.' || uid::text || '@cpmsatis.local',
           'fbtb-no-login-' || uid::text,
           now(), now(), now(),
           '{"provider":"email","providers":["email"]}'::jsonb,
           jsonb_build_object('username', uname, 'display_name', uname)
      from ids
    returning id
  )
  select array_agg(id) into v_ids from ins;

  if v_ids is null then
    return 0;
  end if;

  v_made := cardinality(v_ids);

  update public.profiles
     set hidden_from_panel = not coalesce(p_visible, false)
   where id = any(v_ids);

  insert into public.fbtb_members (id)
  select unnest(v_ids)
  on conflict do nothing;

  return v_made;
end; $$;
revoke all on function public.fbtb_bulk_members(text, boolean, integer) from public;
revoke all on function public.fbtb_bulk_members(text, boolean, integer) from authenticated;

-- ---------- 2) Toplu üye oluştur (tek seferde 5.000'e kadar anında) ----------
drop function if exists public.fbtb_create_members(integer, text, boolean);
drop function if exists public.fbtb_create_members(integer, text);

create or replace function public.fbtb_create_members(
  p_count integer,
  p_name text,
  p_visible boolean default false
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_count integer := greatest(1, least(coalesce(p_count, 0), 1000000));
  v_chunk integer := 5000;
  v_name text := nullif(trim(coalesce(p_name, '')), '');
  v_made integer := 0;
  v_visible boolean := coalesce(p_visible, false);
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  if v_count <= v_chunk then
    v_made := public.fbtb_bulk_members(v_name, v_visible, v_count);
    return jsonb_build_object(
      'ok', true,
      'created', v_made,
      'queued', 0,
      'total', (select count(*) from public.fbtb_members)
    );
  end if;

  insert into public.fbtb_batches (owner_id, requested, per_hour, made, name_template, next_run_at, visible_in_panel)
  values (auth.uid(), v_count, v_chunk, 0, v_name, now(), v_visible);

  v_made := public.fbtb_tick();

  return jsonb_build_object(
    'ok', true,
    'created', v_made,
    'queued', greatest(v_count - v_made, 0),
    'total', (select count(*) from public.fbtb_members)
  );
end; $$;
grant execute on function public.fbtb_create_members(integer, text, boolean) to authenticated;

-- ---------- 3) Kuyruk tiki (her turda 5.000 üye) ----------
create or replace function public.fbtb_tick()
returns integer language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_chunk constant integer := 5000;
  v_need integer;
  v_made integer := 0;
  v_created integer;
begin
  perform set_config('statement_timeout', '120s', true);

  for r in
    select * from public.fbtb_batches
     where made < requested
     order by created_at
     limit 5
  loop
    v_need := least(v_chunk - v_made, r.requested - r.made);
    if v_need > 0 then
      begin
        v_created := public.fbtb_bulk_members(r.name_template, r.visible_in_panel, v_need);
      exception
        when query_canceled then
          v_created := 0;
      end;

      if v_created > 0 then
        update public.fbtb_batches
           set made = made + v_created,
               next_run_at = now()
         where id = r.id;
        v_made := v_made + v_created;
      end if;
    end if;

    exit when v_made >= v_chunk;
  end loop;

  return v_made;
end; $$;
grant execute on function public.fbtb_tick() to authenticated;

-- ---------- 4) Üretimi durdur ----------
create or replace function public.fbtb_stop_production()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_remaining integer;
  v_stopped integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select coalesce(sum(requested - made), 0) into v_remaining
    from public.fbtb_batches
   where made < requested;

  update public.fbtb_batches
     set requested = made,
         next_run_at = now() + interval '100 years'
   where made < requested;
  get diagnostics v_stopped = row_count;

  return jsonb_build_object(
    'ok', true,
    'stopped_batches', v_stopped,
    'cancelled', v_remaining,
    'total', (select count(*) from public.fbtb_members)
  );
end; $$;
grant execute on function public.fbtb_stop_production() to authenticated;

-- ---------- 5) Tüm FBTB fonksiyonlarına 120 sn süre tanı ----------
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname like 'fbtb\_%'
  loop
    execute format('alter function %s set statement_timeout = %L', r.sig, '120s');
  end loop;
end $$;

-- ---------- 6) Üye listesi için index ----------
create index if not exists fbtb_members_created_at_idx
  on public.fbtb_members (created_at desc);

create or replace function public.fbtb_list_members(p_limit integer default 200)
returns table (id uuid, username text, avatar_url text, created_at timestamptz)
language plpgsql security definer set search_path = public as $$
begin
  perform set_config('statement_timeout', '120s', true);
  return query
    select p.id, p.username, p.avatar_url, m.created_at
      from public.fbtb_members m
      join public.profiles p on p.id = m.id
     order by m.created_at desc
     limit greatest(1, least(coalesce(p_limit, 200), 1000));
end; $$;
grant execute on function public.fbtb_list_members(integer) to authenticated;

-- ---------- 7) Seçilen üyeleri sil (1.000'lik parçalar) ----------
create or replace function public.fbtb_delete_members(p_ids uuid[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ids uuid[];
  v_chunk uuid[];
  v_deleted integer := 0;
  v_made integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  if p_ids is null or cardinality(p_ids) = 0 then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;

  perform set_config('statement_timeout', '120s', true);

  select array_agg(m.id) into v_ids from public.fbtb_members m where m.id = any(p_ids);
  if v_ids is null then
    return jsonb_build_object('ok', true, 'deleted', 0, 'remaining', (select count(*) from public.fbtb_members));
  end if;

  loop
    v_chunk := v_ids[v_made + 1 : v_made + 1000];
    exit when v_chunk is null or cardinality(v_chunk) = 0;

    delete from auth.users where id = any(v_chunk);
    get diagnostics v_deleted = row_count;

    delete from public.fbtb_members where id = any(v_chunk);

    v_made := v_made + cardinality(v_chunk);
  end loop;

  return jsonb_build_object(
    'ok', true,
    'deleted', v_made,
    'remaining', (select count(*) from public.fbtb_members)
  );
end; $$;
grant execute on function public.fbtb_delete_members(uuid[]) to authenticated;

-- ---------- 8) Tüm üretilen üyeleri sil (her çağrıda 5.000) ----------
-- Menü, "remaining" sıfır olana kadar bu fonksiyonu tekrar çağırır.
create or replace function public.fbtb_delete_all_members()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ids uuid[];
  v_deleted integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  perform set_config('statement_timeout', '120s', true);

  -- Silme başlarken bekleyen üretimi durdur
  update public.fbtb_batches
     set requested = made,
         next_run_at = now() + interval '100 years'
   where made < requested;

  select array_agg(id) into v_ids
    from (select id from public.fbtb_members order by created_at limit 5000) t;

  if v_ids is null then
    return jsonb_build_object('ok', true, 'deleted', 0, 'remaining', 0);
  end if;

  delete from auth.users where id = any(v_ids);
  get diagnostics v_deleted = row_count;

  delete from public.fbtb_members where id = any(v_ids);

  return jsonb_build_object(
    'ok', true,
    'deleted', v_deleted,
    'remaining', (select count(*) from public.fbtb_members)
  );
end; $$;
grant execute on function public.fbtb_delete_all_members() to authenticated;

notify pgrst, 'reload schema';
