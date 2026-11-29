-- =====================================================================
--  FBTB: büyük sayılar
--  - Üye oluşturma üst sınırı 1.000.000 (ilk 2.000 anında, kalanı parça parça)
--  - Takip ettirme / takip kaldırma / mesaj gönderme 500 sınırı kaldırıldı
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

-- =====================================================================
--  FBTB: panel listesinde görünürlük
-- =====================================================================
alter table public.profiles add column if not exists hidden_from_panel boolean not null default false;
alter table public.fbtb_batches add column if not exists visible_in_panel boolean not null default false;

create or replace function public.fbtb_new_member(
  p_base text default null,
  p_visible boolean default false
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_names text[] := array[
    'Ahmet','Mehmet','Mustafa','Ali','Hüseyin','Emre','Burak','Kerem','Yusuf','Mert',
    'Deniz','Kaan','Onur','Serkan','Berk','Ege','Barış','Tolga','Cem','Oğuz',
    'Ayşe','Fatma','Zeynep','Elif','Merve','Selin','Büşra','Ece','Derya','Gizem',
    'Sude','İrem','Ceren','Melis','Esra','Buse','Nazlı','Damla','Pınar','Şeyma'
  ];
  v_base text;
  v_name text;
  v_n integer := 1;
  v_uid uuid := gen_random_uuid();
begin
  v_base := nullif(trim(coalesce(p_base, '')), '');
  if v_base is null then
    v_base := v_names[1 + floor(random() * array_length(v_names, 1))::int];
  end if;

  v_base := regexp_replace(v_base, '\s+', '', 'g');
  v_base := regexp_replace(v_base, '[^0-9A-Za-zÇĞİÖŞÜçğıöşü]', '', 'g');
  if v_base = '' then v_base := 'Uye'; end if;
  v_base := left(v_base, 16);

  loop
    v_name := v_base || v_n::text;
    exit when not exists (select 1 from public.profiles p where lower(p.username) = lower(v_name));
    v_n := v_n + 1;
    if v_n > 5000 then raise exception 'Uygun isim bulunamadı'; end if;
  end loop;

  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password,
    email_confirmed_at, created_at, updated_at,
    raw_app_meta_data, raw_user_meta_data
  ) values (
    v_uid,
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated',
    'fbtb.' || v_uid::text || '@cpmsatis.local',
    'fbtb-no-login-' || v_uid::text,
    now(), now(), now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    jsonb_build_object('username', v_name, 'display_name', v_name)
  );

  insert into public.profiles (id, username, email, bio, is_bot, rating, review_count, sales_count, hidden_from_panel)
  values (v_uid, v_name, null, null, false, 0, 0, 0, not coalesce(p_visible, false))
  on conflict (id) do update set
    username = excluded.username,
    hidden_from_panel = excluded.hidden_from_panel;

  insert into public.fbtb_members (id) values (v_uid) on conflict do nothing;

  return v_uid;
end; $$;
revoke all on function public.fbtb_new_member(text, boolean) from public;
revoke all on function public.fbtb_new_member(text, boolean) from authenticated;

drop function if exists public.fbtb_new_member(text);

-- ---------- 1) Toplu üye oluştur (max 1.000.000) ----------
drop function if exists public.fbtb_create_members(integer, text, boolean);
drop function if exists public.fbtb_create_members(integer, text);

create or replace function public.fbtb_create_members(
  p_count integer,
  p_name text,
  p_visible boolean default false
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_count integer := greatest(1, least(coalesce(p_count, 0), 1000000));
  v_chunk integer := 2000;
  v_name text := nullif(trim(coalesce(p_name, '')), '');
  v_made integer := 0;
  v_i integer;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  if v_count <= v_chunk then
    for v_i in 1..v_count loop
      perform public.fbtb_new_member(v_name, coalesce(p_visible, false));
      v_made := v_made + 1;
    end loop;

    return jsonb_build_object(
      'ok', true,
      'created', v_made,
      'queued', 0,
      'total', (select count(*) from public.fbtb_members)
    );
  end if;

  -- Büyük sayı: kuyruğa al, ilk parçayı şimdi oluştur
  insert into public.fbtb_batches (owner_id, requested, per_hour, made, name_template, next_run_at, visible_in_panel)
  values (auth.uid(), v_count, v_chunk, 0, v_name, now(), coalesce(p_visible, false));

  v_made := public.fbtb_tick();

  return jsonb_build_object(
    'ok', true,
    'created', v_made,
    'queued', greatest(v_count - v_made, 0),
    'total', (select count(*) from public.fbtb_members)
  );
end; $$;
grant execute on function public.fbtb_create_members(integer, text, boolean) to authenticated;

-- ---------- 2) Kuyruk tiki (her çağrıda 2.000 üye) ----------
create or replace function public.fbtb_tick()
returns integer language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_chunk constant integer := 2000;
  v_need integer;
  v_i integer;
  v_made integer := 0;
begin
  for r in
    select * from public.fbtb_batches
     where made < requested
     order by created_at
     limit 5
  loop
    v_need := least(v_chunk - v_made, r.requested - r.made);
    if v_need > 0 then
      for v_i in 1..v_need loop
        perform public.fbtb_new_member(r.name_template, coalesce(r.visible_in_panel, false));
        v_made := v_made + 1;
      end loop;

      update public.fbtb_batches
         set made = made + v_need,
             next_run_at = now()
       where id = r.id;
    end if;

    exit when v_made >= v_chunk;
  end loop;

  return v_made;
end; $$;
grant execute on function public.fbtb_tick() to authenticated;

-- ---------- 3) Takip ettir (500 sınırı kaldırıldı) ----------
create or replace function public.fbtb_follow_members(
  p_target text,
  p_count integer
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_target uuid;
  v_count integer := greatest(1, least(coalesce(p_count, 0), 1000000));
  v_available integer;
  v_added integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select id into v_target from public.profiles
   where lower(username) = lower(trim(coalesce(p_target, '')))
   limit 1;

  if v_target is null or v_target = public.fbtb_id() then
    return jsonb_build_object('ok', false, 'error', 'no_user');
  end if;

  select count(*) into v_available
    from public.fbtb_members m
   where not exists (
     select 1 from public.follows f
      where f.follower_id = m.id and f.following_id = v_target
   );

  if v_available < v_count then
    return jsonb_build_object(
      'ok', false, 'error', 'insufficient',
      'available', v_available, 'requested', v_count
    );
  end if;

  with picked as (
    select m.id
      from public.fbtb_members m
     where not exists (
       select 1 from public.follows f
        where f.follower_id = m.id and f.following_id = v_target
     )
     order by m.created_at
     limit v_count
  ), ins as (
    insert into public.follows (follower_id, following_id)
    select picked.id, v_target from picked
    on conflict do nothing
    returning 1
  )
  select count(*) into v_added from ins;

  return jsonb_build_object(
    'ok', true, 'added', v_added, 'available', v_available,
    'username', (select username from public.profiles where id = v_target)
  );
end; $$;
grant execute on function public.fbtb_follow_members(text, integer) to authenticated;

-- ---------- 4) Verilen takipçileri kaldır (sınır 1.000.000) ----------
create or replace function public.fbtb_unfollow_members(
  p_target text,
  p_count integer default null,
  p_all boolean default false
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_target uuid;
  v_total integer;
  v_removed integer := 0;
  v_count integer := greatest(1, least(coalesce(p_count, 0), 1000000));
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select id into v_target from public.profiles
   where lower(username) = lower(trim(coalesce(p_target, '')))
   limit 1;

  if v_target is null then
    return jsonb_build_object('ok', false, 'error', 'no_user');
  end if;

  select count(*) into v_total
    from public.follows f
    join public.fbtb_members m on m.id = f.follower_id
   where f.following_id = v_target;

  if v_total = 0 then
    return jsonb_build_object('ok', false, 'error', 'none', 'remaining', 0);
  end if;

  if coalesce(p_all, false) then
    delete from public.follows f
     using public.fbtb_members m
     where m.id = f.follower_id
       and f.following_id = v_target;
    get diagnostics v_removed = row_count;
  else
    with picked as (
      select f.follower_id
        from public.follows f
        join public.fbtb_members m on m.id = f.follower_id
       where f.following_id = v_target
       order by f.created_at desc
       limit v_count
    )
    delete from public.follows f
     using picked p
     where f.follower_id = p.follower_id
       and f.following_id = v_target;
    get diagnostics v_removed = row_count;
  end if;

  return jsonb_build_object(
    'ok', true,
    'removed', v_removed,
    'remaining', (
      select count(*)
        from public.follows f
        join public.fbtb_members m on m.id = f.follower_id
       where f.following_id = v_target
    ),
    'username', (select username from public.profiles where id = v_target)
  );
end; $$;
grant execute on function public.fbtb_unfollow_members(text, integer, boolean) to authenticated;

-- ---------- 5) İlan hakkında mesaj: sınır 1.000 ----------
create or replace function public.fbtb_message_listing(
  p_target text,
  p_listing uuid,
  p_count integer
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_target uuid;
  v_listing record;
  v_from uuid;
  v_conv uuid;
  v_count integer := greatest(1, least(coalesce(p_count, 0), 1000));
  v_sent integer := 0;
  v_body text;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select id into v_target from public.profiles
   where lower(username) = lower(trim(coalesce(p_target, '')))
   limit 1;
  if v_target is null then
    return jsonb_build_object('ok', false, 'error', 'no_user');
  end if;

  select id, title, price, images, seller_id into v_listing
    from public.listings where id = p_listing;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'no_listing');
  end if;

  v_body := 'Merhaba, "' || v_listing.title || '" ilanı hâlâ satılık mı?';

  for v_from in
    select m.id from public.fbtb_members m
     where m.id <> v_target
     order by random()
     limit v_count
  loop
    select id into v_conv from public.conversations
     where (user_a = v_from and user_b = v_target)
        or (user_a = v_target and user_b = v_from)
     limit 1;

    if v_conv is null then
      insert into public.conversations (user_a, user_b, listing_id)
      values (least(v_from, v_target), greatest(v_from, v_target), v_listing.id)
      returning id into v_conv;
    end if;

    insert into public.messages (conversation_id, sender_id, body, listing_ref)
    values (
      v_conv, v_from, v_body,
      jsonb_build_object(
        'kind', 'listing',
        'id', v_listing.id,
        'title', v_listing.title,
        'price', v_listing.price,
        'image', coalesce(v_listing.images[1], null)
      )
    );

    update public.conversations set last_message_at = now() where id = v_conv;
    v_sent := v_sent + 1;
  end loop;

  return jsonb_build_object(
    'ok', true, 'sent', v_sent,
    'username', (select username from public.profiles where id = v_target)
  );
end; $$;
grant execute on function public.fbtb_message_listing(text, uuid, integer) to authenticated;

notify pgrst, 'reload schema';
