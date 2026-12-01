-- =====================================================================
--  TAKİP SİSTEMİ + FBTB (FakeMemberTransferBot)
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır.
--  Tekrar çalıştırılabilir (idempotent).
-- =====================================================================

-- =====================================================================
--  1) TAKİP / TAKİPÇİ SİSTEMİ
-- =====================================================================
create table if not exists public.follows (
  follower_id uuid not null references public.profiles (id) on delete cascade,
  following_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (follower_id, following_id),
  constraint follows_not_self check (follower_id <> following_id)
);
create index if not exists follows_following_idx on public.follows (following_id);
create index if not exists follows_follower_idx on public.follows (follower_id);

alter table public.follows enable row level security;

drop policy if exists "Takip listesi herkese açık" on public.follows;
create policy "Takip listesi herkese açık" on public.follows for select
  using (true);

drop policy if exists "Takip et" on public.follows;
create policy "Takip et" on public.follows for insert to authenticated
  with check (
    follower_id = auth.uid()
    and following_id <> auth.uid()
    and not exists (
      select 1 from public.profiles p
       where p.id = following_id and coalesce(p.is_bot, false)
    )
  );

drop policy if exists "Takipten çık" on public.follows;
create policy "Takipten çık" on public.follows for delete to authenticated
  using (follower_id = auth.uid());

create or replace function public.follow_counts(p_user uuid)
returns jsonb language sql security definer stable set search_path = public as $$
  select jsonb_build_object(
    'followers', (select count(*) from public.follows where following_id = p_user),
    'following', (select count(*) from public.follows where follower_id = p_user)
  );
$$;
grant execute on function public.follow_counts(uuid) to anon, authenticated;

create or replace function public.follow_toggle(p_target uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me uuid := auth.uid();
  v_target_name text;
  v_following boolean;
  v_counts jsonb;
begin
  if v_me is null then raise exception 'Giriş yapmalısın'; end if;
  if p_target is null or p_target = v_me then raise exception 'Kendini takip edemezsin'; end if;
  if exists (select 1 from public.profiles where id = p_target and coalesce(is_bot, false)) then
    raise exception 'Bot hesapları takip edilemez';
  end if;

  select username into v_target_name from public.profiles where id = p_target;
  if v_target_name is null then raise exception 'Kullanıcı bulunamadı'; end if;

  if exists (select 1 from public.follows where follower_id = v_me and following_id = p_target) then
    delete from public.follows where follower_id = v_me and following_id = p_target;
    v_following := false;
  else
    insert into public.follows (follower_id, following_id) values (v_me, p_target)
      on conflict do nothing;
    v_following := true;

    perform public.notify(
      p_target,
      'follow',
      'Yeni takipçi',
      coalesce((select username from public.profiles where id = v_me), 'Bir kullanıcı') || ' seni takip etmeye başladı.',
      '/kullanici/?id=' || v_me::text
    );
  end if;

  v_counts := public.follow_counts(p_target);
  return jsonb_build_object('following', v_following, 'counts', v_counts);
end; $$;
grant execute on function public.follow_toggle(uuid) to authenticated;

create or replace function public.follow_list(p_user uuid, p_kind text default 'followers')
returns table (id uuid, username text, avatar_url text, staff_tag text, is_bot boolean)
language sql security definer stable set search_path = public as $$
  select p.id, p.username, p.avatar_url, p.staff_tag, coalesce(p.is_bot, false)
    from public.follows f
    join public.profiles p
      on p.id = case when lower(coalesce(p_kind, 'followers')) = 'following'
                     then f.following_id else f.follower_id end
   where case when lower(coalesce(p_kind, 'followers')) = 'following'
              then f.follower_id else f.following_id end = p_user
   order by f.created_at desc
   limit 60;
$$;
grant execute on function public.follow_list(uuid, text) to anon, authenticated;

-- =====================================================================
--  2) FBTB BOTU (yalnızca kurucu)
-- =====================================================================
create or replace function public.fbtb_id() returns uuid
language sql immutable as $$ select '00000000-0000-4000-8000-00000000fb7b'::uuid $$;
revoke all on function public.fbtb_id() from public;
grant execute on function public.fbtb_id() to anon, authenticated;

-- Bot etiketi: staff_tag kısıtı 'fbtb' değerine de izin vermeli
alter table public.profiles drop constraint if exists profiles_staff_tag_check;
alter table public.profiles add constraint profiles_staff_tag_check
  check (staff_tag is null or staff_tag in ('owner', 'moderator', 'bot', 'fbtb'));

-- Bot hesabının auth kaydı + profili
create or replace function public.fbtb_ensure_profile()
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_bot uuid := public.fbtb_id();
  v_name text := 'FakeMemberTransferBot';
begin
  if not exists (select 1 from auth.users where id = v_bot) then
    insert into auth.users (
      id, instance_id, aud, role, email, encrypted_password,
      email_confirmed_at, created_at, updated_at,
      raw_app_meta_data, raw_user_meta_data
    ) values (
      v_bot,
      '00000000-0000-0000-0000-000000000000',
      'authenticated', 'authenticated',
      'fbtb@cpmsatis.local',
      'fbtb-no-login',
      now(), now(), now(),
      '{"provider":"email","providers":["email"]}'::jsonb,
      jsonb_build_object('username', lower(v_name))
    );
  end if;

  perform set_config('app.bot_admin', 'on', true);

  insert into public.profiles (id, username, email, bio, is_bot, staff_tag, rating, review_count, sales_count)
  values (
    v_bot, v_name, null,
    'Kurucuya özel yardımcı bot. Sohbette /botmenu yazarak yönetim menüsünü aç.',
    true, 'fbtb', 0, 0, 0
  )
  on conflict (id) do update set
    is_bot = true,
    staff_tag = 'fbtb'
  where profiles.staff_tag is distinct from 'fbtb';

  perform set_config('app.bot_admin', 'off', true);

  return v_bot;
end; $$;
revoke all on function public.fbtb_ensure_profile() from public;
grant execute on function public.fbtb_ensure_profile() to authenticated;

-- Sahte üyeler
create table if not exists public.fbtb_members (
  id uuid primary key references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.fbtb_members enable row level security;
drop policy if exists "FBTB üyeleri yalnız kurucu" on public.fbtb_members;
create policy "FBTB üyeleri yalnız kurucu" on public.fbtb_members for select to authenticated
  using (public.is_owner());

-- Saatlik üretim kuyruğu
create table if not exists public.fbtb_batches (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid,
  requested integer not null,
  per_hour integer not null,
  made integer not null default 0,
  name_template text,
  next_run_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
alter table public.fbtb_batches enable row level security;
drop policy if exists "FBTB partileri yalnız kurucu" on public.fbtb_batches;
create policy "FBTB partileri yalnız kurucu" on public.fbtb_batches for select to authenticated
  using (public.is_owner());

-- Menü durumu (kaldığı yerden devam)
create table if not exists public.fbtb_menu (
  owner_id uuid primary key references public.profiles (id) on delete cascade,
  is_open boolean not null default false,
  draft jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.fbtb_menu enable row level security;
drop policy if exists "FBTB menüsü yalnız kurucu" on public.fbtb_menu;
create policy "FBTB menüsü yalnız kurucu" on public.fbtb_menu for select to authenticated
  using (owner_id = auth.uid() or public.is_owner());

-- ---------- 2.1) Tek sahte üye üret ----------
create or replace function public.fbtb_new_member(p_base text default null)
returns uuid language plpgsql security definer set search_path = public as $$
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

  insert into public.profiles (id, username, email, bio, is_bot, rating, review_count, sales_count)
  values (v_uid, v_name, null, null, false, 0, 0, 0)
  on conflict (id) do update set username = excluded.username;

  insert into public.fbtb_members (id) values (v_uid) on conflict do nothing;

  return v_uid;
end; $$;
-- Üye üretimi yalnızca yukarıdaki kurucu fonksiyonlarından çağrılır
revoke all on function public.fbtb_new_member(text) from public;
revoke all on function public.fbtb_new_member(text) from authenticated;

-- ---------- 2.1b) Toplu üretim (tek cümle) ----------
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

  -- Aynı isimle üretilmiş en büyük numarayı bul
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

-- ---------- 2.2) Saatlik üretim tiki ----------
create or replace function public.fbtb_tick()
returns integer language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_chunk constant integer := 2000;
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

-- ---------- 2.3) Menü: durum oku / kaydet / kapat ----------
create or replace function public.fbtb_menu_get()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me uuid := auth.uid();
  v_row public.fbtb_menu;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select * into v_row from public.fbtb_menu where owner_id = v_me;
  if not found then
    insert into public.fbtb_menu (owner_id) values (v_me)
      on conflict (owner_id) do nothing
      returning * into v_row;
    if v_row is null then select * into v_row from public.fbtb_menu where owner_id = v_me; end if;
  end if;

  return jsonb_build_object(
    'is_open', coalesce(v_row.is_open, false),
    'draft', coalesce(v_row.draft, '{}'::jsonb),
    'members', (select count(*) from public.fbtb_members),
    'pending', coalesce((select sum(requested - made) from public.fbtb_batches where made < requested), 0),
    'follows', (select count(*) from public.follows f join public.fbtb_members m on m.id = f.follower_id),
    'messages', (select count(*) from public.messages m join public.fbtb_members x on x.id = m.sender_id)
  );
end; $$;
grant execute on function public.fbtb_menu_get() to authenticated;

create or replace function public.fbtb_menu_save(p_patch jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me uuid := auth.uid();
  v_draft jsonb;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  insert into public.fbtb_menu (owner_id, draft, updated_at)
  values (v_me, coalesce(p_patch, '{}'::jsonb), now())
  on conflict (owner_id) do update
    set draft = coalesce(fbtb_menu.draft, '{}'::jsonb) || coalesce(p_patch, '{}'::jsonb),
        updated_at = now()
  returning draft into v_draft;

  return coalesce(v_draft, '{}'::jsonb);
end; $$;
grant execute on function public.fbtb_menu_save(jsonb) to authenticated;

create or replace function public.fbtb_menu_close()
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  insert into public.fbtb_menu (owner_id, is_open, updated_at)
  values (auth.uid(), false, now())
  on conflict (owner_id) do update set is_open = false, updated_at = now();
end; $$;
grant execute on function public.fbtb_menu_close() to authenticated;

-- ---------- 2.4) FBTB sohbeti + /botmenu komutu ----------
create or replace function public.fbtb_open_chat()
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_bot uuid := public.fbtb_ensure_profile();
  v_conv uuid;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select id into v_conv from public.conversations
   where (user_a = auth.uid() and user_b = v_bot) or (user_a = v_bot and user_b = auth.uid())
   limit 1;

  if v_conv is null then
    insert into public.conversations (user_a, user_b)
    values (least(auth.uid(), v_bot), greatest(auth.uid(), v_bot))
    returning id into v_conv;
  end if;

  if not exists (select 1 from public.messages m where m.conversation_id = v_conv) then
    insert into public.messages (conversation_id, sender_id, body, kind)
    values (v_conv, v_bot, 'FBTB hazır. Yönetim menüsü için /botmenu yaz.', 'text');
    update public.conversations set last_message_at = now() where id = v_conv;
  end if;

  return v_conv;
end; $$;
grant execute on function public.fbtb_open_chat() to authenticated;

create or replace function public.fbtb_command(p_command text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_bot uuid := public.fbtb_ensure_profile();
  v_conv uuid;
  v_msg uuid;
  v_cmd text;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  v_cmd := lower(trim(coalesce(p_command, '')));
  v_cmd := replace(v_cmd, ' ', '');
  if v_cmd not in ('/botmenu', 'botmenu') then
    return jsonb_build_object('ok', false, 'error', 'unknown_command');
  end if;

  v_conv := public.fbtb_open_chat();

  -- Eski menü kartlarını temizle; tek kart kalsın
  delete from public.messages
   where conversation_id = v_conv and kind = 'fbtb_menu';

  insert into public.fbtb_menu (owner_id, is_open, updated_at)
  values (auth.uid(), true, now())
  on conflict (owner_id) do update set is_open = true, updated_at = now();

  insert into public.messages (conversation_id, sender_id, body, kind, meta)
  values (v_conv, v_bot, 'Yönetim menüsü', 'fbtb_menu', jsonb_build_object('owner', auth.uid()))
  returning id into v_msg;

  update public.conversations set last_message_at = now() where id = v_conv;

  return jsonb_build_object('ok', true, 'conversation_id', v_conv, 'message_id', v_msg);
end; $$;
grant execute on function public.fbtb_command(text) to authenticated;

-- ---------- 2.5) Profil düzenleme (görsel / isim / açıklama) ----------
create or replace function public.fbtb_profile_update(
  p_username text,
  p_bio text,
  p_avatar text
) returns void language plpgsql security definer set search_path = public as $$
declare
  v_bot uuid := public.fbtb_ensure_profile();
  v_name text;
  v_avatar text;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  v_name := trim(coalesce(p_username, ''));
  v_name := regexp_replace(v_name, '\s+', ' ', 'g');
  v_name := regexp_replace(v_name, '[^0-9A-Za-zÇĞİÖŞÜçğıöşü._ ]', '', 'g');

  if length(v_name) < 3 or length(v_name) > 32 then
    raise exception 'Bot adı 3-32 karakter olmalı';
  end if;
  if exists (
    select 1 from public.profiles
     where lower(username) = lower(v_name) and id <> v_bot
  ) then
    raise exception 'Bu isim başka bir hesapta kullanılıyor';
  end if;

  v_avatar := nullif(trim(coalesce(p_avatar, '')), '');

  perform set_config('app.bot_admin', 'on', true);

  update public.profiles
     set username = v_name,
         bio = nullif(trim(coalesce(p_bio, '')), ''),
         avatar_url = coalesce(v_avatar, avatar_url)
   where id = v_bot;

  perform set_config('app.bot_admin', 'off', true);
end; $$;
grant execute on function public.fbtb_profile_update(text, text, text) to authenticated;

-- ---------- 2.6) Toplu üye oluştur (hepsi anında) ----------
drop function if exists public.fbtb_create_members(integer, integer, text);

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
grant execute on function public.fbtb_create_members(integer, text) to authenticated;

-- ---------- 2.6b) Oluşturulan üyeleri listele ----------
create or replace function public.fbtb_list_members(p_limit integer default 200)
returns table (id uuid, username text, avatar_url text, created_at timestamptz)
language sql security definer stable set search_path = public as $$
  select p.id, p.username, p.avatar_url, m.created_at
    from public.fbtb_members m
    join public.profiles p on p.id = m.id
   order by m.created_at desc
   limit greatest(1, least(coalesce(p_limit, 200), 1000));
$$;
grant execute on function public.fbtb_list_members(integer) to authenticated;

-- ---------- 2.6c) Seçilen / tüm üyeleri sil ----------
create or replace function public.fbtb_delete_members(p_ids uuid[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ids uuid[];
  v_deleted integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  if p_ids is null or cardinality(p_ids) = 0 then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;

  select array_agg(m.id) into v_ids
    from public.fbtb_members m
   where m.id = any(p_ids);

  if v_ids is null then
    return jsonb_build_object('ok', true, 'deleted', 0, 'remaining', (select count(*) from public.fbtb_members));
  end if;

  delete from auth.users where id = any(v_ids);
  get diagnostics v_deleted = row_count;
  delete from public.fbtb_members where id = any(v_ids);

  return jsonb_build_object('ok', true, 'deleted', v_deleted, 'remaining', (select count(*) from public.fbtb_members));
end; $$;
grant execute on function public.fbtb_delete_members(uuid[]) to authenticated;

create or replace function public.fbtb_delete_all_members()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ids uuid[];
  v_deleted integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select array_agg(id) into v_ids from public.fbtb_members;
  if v_ids is null then
    return jsonb_build_object('ok', true, 'deleted', 0, 'remaining', 0);
  end if;

  delete from auth.users where id = any(v_ids);
  get diagnostics v_deleted = row_count;
  delete from public.fbtb_members where id = any(v_ids);
  delete from public.fbtb_batches where made < requested;

  return jsonb_build_object('ok', true, 'deleted', v_deleted, 'remaining', 0);
end; $$;
grant execute on function public.fbtb_delete_all_members() to authenticated;

-- ---------- 2.7) Sahte üyelere takip ettir ----------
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

-- ---------- 2.7b) Verilen takipçileri kaldır ----------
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

-- ---------- 2.8) Sahte üyelerle ilan hakkında DM gönder ----------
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

-- ---------- 2.9) Seçim listeleri ----------
create or replace function public.fbtb_search_users(p_q text)
returns table (id uuid, username text, avatar_url text)
language sql security definer stable set search_path = public as $$
  select p.id, p.username, p.avatar_url
    from public.profiles p
   where not coalesce(p.is_bot, false)
     and not exists (select 1 from public.fbtb_members m where m.id = p.id)
     and (coalesce(trim(p_q), '') = '' or p.username ilike '%' || trim(p_q) || '%')
   order by p.username
   limit 8;
$$;
grant execute on function public.fbtb_search_users(text) to authenticated;

create or replace function public.fbtb_search_listings(p_q text)
returns table (id uuid, title text, price numeric, username text)
language sql security definer stable set search_path = public as $$
  select l.id, l.title, l.price, p.username
    from public.listings l
    join public.profiles p on p.id = l.seller_id
   where l.status = 'active'
     and (coalesce(trim(p_q), '') = '' or l.title ilike '%' || trim(p_q) || '%')
   order by l.created_at desc
   limit 8;
$$;
grant execute on function public.fbtb_search_listings(text) to authenticated;

-- ---------- 2.9b) Üretimi durdur ----------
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

-- ---------- 2.10) Durum kartı ----------
create or replace function public.fbtb_status()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  return jsonb_build_object(
    'members', (select count(*) from public.fbtb_members),
    'pending', coalesce((select sum(requested - made) from public.fbtb_batches where made < requested), 0),
    'follows', (select count(*) from public.follows f join public.fbtb_members m on m.id = f.follower_id),
    'messages', (select count(*) from public.messages msg join public.fbtb_members x on x.id = msg.sender_id)
  );
end; $$;
grant execute on function public.fbtb_status() to authenticated;

-- =====================================================================
--  3) FBTB'ye DM KİLİDİ (kurucu dışında kimse yazamaz)
-- =====================================================================
drop policy if exists "Sohbet açılabilir" on public.conversations;
create policy "Sohbet açılabilir" on public.conversations for insert to authenticated
  with check (
    auth.uid() in (user_a, user_b)
    and user_a <> user_b
    and (
      public.is_owner()
      or not exists (
        select 1 from public.profiles p
         where p.id in (user_a, user_b)
           and p.id <> auth.uid()
           and lower(coalesce(p.staff_tag, '')) = 'fbtb'
      )
    )
  );

drop policy if exists "Mesaj gönderme" on public.messages;
create policy "Mesaj gönderme" on public.messages for insert to authenticated
  with check (
    sender_id = auth.uid()
    and exists (
      select 1 from public.conversations c
       where c.id = conversation_id
         and (c.user_a = auth.uid() or c.user_b = auth.uid())
    )
    and (
      public.is_owner()
      or not exists (
        select 1 from public.conversations c
          join public.profiles p
            on p.id = case when c.user_a = auth.uid() then c.user_b else c.user_a end
         where c.id = conversation_id
           and lower(coalesce(p.staff_tag, '')) = 'fbtb'
      )
    )
  );

-- =====================================================================
--  4) Rozet: FBTB
-- =====================================================================
do $$
begin
  perform public.fbtb_ensure_profile();
  perform public.fbtb_seed_owner_chats();
end $$;

notify pgrst, 'reload schema';
