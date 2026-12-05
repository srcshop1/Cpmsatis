-- =====================================================================
--  FBTB: gerçek hız (5.000+/saniye)
--  Yavaşlığın sebebi: her sahte üye için tek tek çalışan
--  on_auth_user_created trigger'ı + her satırda açılan alt işlem.
--  1) handle_new_user sadeleştirildi (alt işlem yok)
--  2) Toplu üretimde trigger kapatılır, profiller tek cümlede yazılır
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar edilebilir).
-- =====================================================================

create sequence if not exists public.fbtb_member_seq start 1;

create index if not exists profiles_username_lower_idx
  on public.profiles (lower(username));

-- ---------- 1) Kayıt trigger'ı: alt işlem yok, tek sorgu ----------
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_base text;
  v_username text;
  v_avatar text;
begin
  v_base := coalesce(
    nullif(new.raw_user_meta_data ->> 'username', ''),
    nullif(new.raw_user_meta_data ->> 'display_name', ''),
    nullif(new.raw_user_meta_data ->> 'full_name', ''),
    nullif(new.raw_user_meta_data ->> 'name', ''),
    split_part(coalesce(new.email, 'oyuncu'), '@', 1)
  );

  v_username := lower(v_base);
  v_username := regexp_replace(v_username, '\s+', '_', 'g');
  v_username := regexp_replace(v_username, '[^a-z0-9_.]', '', 'g');

  if length(v_username) < 3 then
    v_username := coalesce(nullif(v_username, ''), 'uye') || '_' || substr(new.id::text, 1, 4);
  end if;

  -- İsim zaten alınmışsa sonuna kısa kimlik eklenir (alt işlem açmadan)
  if exists (select 1 from public.profiles p where lower(p.username) = v_username) then
    v_username := left(v_username, 18) || '_' || substr(new.id::text, 1, 6);
  end if;

  v_avatar := coalesce(
    nullif(new.raw_user_meta_data ->> 'avatar_url', ''),
    nullif(new.raw_user_meta_data ->> 'picture', '')
  );

  insert into public.profiles (id, username, email, avatar_url)
  values (new.id, v_username, new.email, v_avatar)
  on conflict (id) do nothing;

  return new;
end; $$;

-- ---------- 2) Toplu üretim: trigger kapalı, tek cümle ----------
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
  v_n integer := greatest(1, least(coalesce(p_count, 0), 20000));
  v_visible boolean := coalesce(p_visible, false);
  v_ids uuid[];
  v_made integer := 0;
  v_trigger_off boolean := false;
begin
  perform set_config('statement_timeout', '120s', true);

  v_base := nullif(trim(coalesce(p_base, '')), '');
  if v_base is null then
    v_base := v_names[1 + floor(random() * array_length(v_names, 1))::int];
  end if;

  v_base := regexp_replace(v_base, '\s+', '', 'g');
  v_base := regexp_replace(v_base, '[^0-9A-Za-zÇĞİÖŞÜçğıöşü]', '', 'g');
  if v_base = '' then v_base := 'Uye'; end if;
  v_base := left(v_base, 12);

  drop table if exists fbtb_bulk_tmp;
  create temp table fbtb_bulk_tmp (id uuid primary key, uname text) on commit drop;

  insert into fbtb_bulk_tmp (id, uname)
  select gen_random_uuid(), v_base || nextval('public.fbtb_member_seq')::text
    from generate_series(1, v_n);

  -- Per-row trigger'ı kapatmayı dene (yetki yoksa normal yola düşer)
  begin
    execute 'alter table auth.users disable trigger on_auth_user_created';
    v_trigger_off := true;
  exception
    when others then
      v_trigger_off := false;
  end;

  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password,
    email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data
  )
  select t.id,
         '00000000-0000-0000-0000-000000000000',
         'authenticated', 'authenticated',
         'fbtb.' || t.id::text || '@cpmsatis.local',
         'fbtb-no-login-' || t.id::text,
         now(), now(), now(),
         '{"provider":"email","providers":["email"]}'::jsonb,
         jsonb_build_object('username', t.uname, 'display_name', t.uname)
    from fbtb_bulk_tmp t;
  get diagnostics v_made = row_count;

  if v_trigger_off then
    -- Profilleri tek cümlede kendimiz yazarız (görünürlük de burada)
    insert into public.profiles (id, username, email, hidden_from_panel, created_at)
    select t.id, t.uname, 'fbtb.' || t.id::text || '@cpmsatis.local', not v_visible, now()
      from fbtb_bulk_tmp t
    on conflict (id) do nothing;

    execute 'alter table auth.users enable trigger on_auth_user_created';
  else
    update public.profiles
       set hidden_from_panel = not v_visible
     where id in (select id from fbtb_bulk_tmp);
  end if;

  insert into public.fbtb_members (id)
  select id from fbtb_bulk_tmp
  on conflict do nothing;

  return v_made;
end; $$;
revoke all on function public.fbtb_bulk_members(text, boolean, integer) from public;
revoke all on function public.fbtb_bulk_members(text, boolean, integer) from authenticated;

-- ---------- 3) Kuyruk tiki: çağrı başına 20.000 ----------
create or replace function public.fbtb_tick()
returns integer language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_made integer := 0;
  v_need integer;
  v_created integer;
begin
  perform set_config('statement_timeout', '120s', true);

  for r in
    select * from public.fbtb_batches
     where made < requested
     order by created_at
     limit 3
  loop
    v_need := least(20000 - v_made, r.requested - r.made);
    exit when v_need <= 0;

    v_created := 0;
    begin
      v_created := public.fbtb_bulk_members(r.name_template, r.visible_in_panel, v_need);
    exception
      when others then
        v_created := 0;
    end;

    exit when coalesce(v_created, 0) <= 0;

    update public.fbtb_batches
       set made = made + v_created,
           next_run_at = now()
     where id = r.id;

    v_made := v_made + v_created;
    exit when v_made >= 20000;
  end loop;

  return v_made;
end; $$;
grant execute on function public.fbtb_tick() to authenticated;

-- ---------- 4) 120 sn süre ----------
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname in ('fbtb_tick', 'fbtb_bulk_members', 'handle_new_user')
  loop
    execute format('alter function %s set statement_timeout = %L', r.sig, '120s');
  end loop;
end $$;

notify pgrst, 'reload schema';
