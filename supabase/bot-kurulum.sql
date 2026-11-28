-- =====================================================================
--  LUMI BOT — kurulum (tek dosya, tekrar çalıştırılabilir)
--  Supabase > SQL Editor içine yapıştırıp bir kez çalıştır.
-- =====================================================================

-- ---------- 1) Alanlar ----------
alter table public.profiles add column if not exists is_bot boolean not null default false;

-- staff_tag kısıtı yalnızca owner/moderator'a izin veriyordu; bot etiketini ekle
alter table public.profiles drop constraint if exists profiles_staff_tag_check;
alter table public.profiles add constraint profiles_staff_tag_check
  check (staff_tag is null or staff_tag in ('owner', 'moderator', 'bot'));
alter table public.messages add column if not exists kind text not null default 'text';
alter table public.messages add column if not exists meta jsonb;

-- ---------- 1b) Erken stub (auth tetikleyicisi bu fonksiyonu çağırabilir) ----------
create or replace function public.bot_setup_for_user(p_user uuid)
returns uuid language sql as $$ select null::uuid $$;

-- ---------- 2) Bot hesabı ----------
do $$
declare
  v_bot uuid := '00000000-0000-4000-8000-00000000b07b';
begin
  if not exists (select 1 from auth.users where id = v_bot) then
    insert into auth.users (
      id, instance_id, aud, role, email, email_confirmed_at, created_at, updated_at,
      raw_app_meta_data, raw_user_meta_data
    ) values (
      v_bot,
      '00000000-0000-0000-0000-000000000000',
      'authenticated',
      'authenticated',
      'bot@cpmsatis.local',
      now(), now(), now(),
      '{"provider":"email","providers":["email"]}'::jsonb,
      '{"username":"lumibot","display_name":"Lumi Bot"}'::jsonb
    );
  end if;

  insert into public.profiles (id, username, email, avatar_url, bio, is_bot, staff_tag, equipped_frame)
  values (
    v_bot,
    'lumibot',
    null,
    '/Cpmsatis/lumi-bot.png',
    'CPM Satış resmi botu. Hoş geldin mesajları, duyurular, anketler ve hediyeler buradan gelir. Bu hesaba mesaj gönderemezsin.',
    true,
    'bot',
    'member'
  )
  on conflict (id) do update set
    email = null,
    avatar_url = '/Cpmsatis/lumi-bot.png',
    bio = excluded.bio,
    is_bot = true,
    staff_tag = 'bot';

  update public.profiles set username = 'lumibot' where id = v_bot
    and not exists (select 1 from public.profiles where username = 'lumibot' and id <> v_bot);
end $$;

create or replace function public.bot_id() returns uuid
language sql immutable as $$ select '00000000-0000-4000-8000-00000000b07b'::uuid $$;

-- ---------- 3) Bot sohbeti + hoş geldin mesajı ----------
create or replace function public.bot_setup_for_user(p_user uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_bot uuid := public.bot_id();
  v_conv uuid;
  v_name text;
  v_welcome text;
begin
  if p_user is null or p_user = v_bot then return null; end if;

  select id into v_conv from public.conversations
   where (user_a = p_user and user_b = v_bot) or (user_a = v_bot and user_b = p_user)
   limit 1;

  if v_conv is null then
    insert into public.conversations (user_a, user_b)
    values (least(p_user, v_bot), greatest(p_user, v_bot))
    returning id into v_conv;
  end if;

  -- Hoş geldin mesajı yalnızca bir kez
  if exists (
    select 1 from public.messages m
     where m.conversation_id = v_conv and m.sender_id = v_bot and m.kind = 'welcome'
  ) then
    return v_conv;
  end if;

  select coalesce(username, 'oyuncu') into v_name from public.profiles where id = p_user;

  v_welcome :=
    'Hoş geldin @' || v_name || '! 👋' || chr(10) || chr(10) ||
    'Ben Lumi Bot 🤖 — CPM Satış''ın rehberi. Kısa rehber:' || chr(10) ||
    '1️⃣ Sağ alttaki ➕ ile ilan ver (15 gün yayında kalır).' || chr(10) ||
    '2️⃣ İlanı gör, satıcıya 💬 mesaj at, anlaş.' || chr(10) ||
    '3️⃣ Beğendiklerini ❤️ favorilere ekle.' || chr(10) ||
    '4️⃣ Sorun olursa Diğer → Destek 📮 yaz, yetkili döner.' || chr(10) || chr(10) ||
    '⚠️ Para/ödeme yok: anlaşmayı kendin yap, acele etme. Şüpheli bir şey görürsen bana veya desteğe bildir.' || chr(10) || chr(10) ||
    'İyi satışlar! 🍀 (Bu hesaba cevap yazamazsın, burası sadece bilgi içindir.)';

  insert into public.messages (conversation_id, sender_id, body, kind, meta)
  values (v_conv, v_bot, v_welcome, 'welcome', jsonb_build_object('username', v_name));

  update public.conversations set last_message_at = now() where id = v_conv;

  return v_conv;
end; $$;

revoke all on function public.bot_setup_for_user(uuid) from public;

-- Giriş yapan kullanıcı için bot sohbetini hazırla
create or replace function public.bot_ensure_conversation()
returns uuid language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then return null; end if;
  return public.bot_setup_for_user(auth.uid());
end; $$;
grant execute on function public.bot_ensure_conversation() to authenticated;

-- Yeni kayıt olan her kullanıcıya hoş geldin mesajı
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
    v_username := v_username || '_' || substr(new.id::text, 1, 4);
  end if;

  v_avatar := coalesce(
    nullif(new.raw_user_meta_data ->> 'avatar_url', ''),
    nullif(new.raw_user_meta_data ->> 'picture', '')
  );

  begin
    insert into public.profiles (id, username, email, avatar_url)
    values (new.id, v_username, new.email, v_avatar)
    on conflict (id) do nothing;
  exception when unique_violation then
    insert into public.profiles (id, username, email, avatar_url)
    values (new.id, left(v_username, 18) || '_' || substr(new.id::text, 1, 6), new.email, v_avatar)
    on conflict (id) do nothing;
  end;

  perform public.bot_setup_for_user(new.id);

  return new;
end; $$;

-- ---------- 4) Bota mesaj atmayı engelle ----------
create or replace function public.guard_bot_dm()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_bot uuid := public.bot_id();
begin
  if new.sender_id = v_bot then
    return new;
  end if;

  if exists (
    select 1 from public.conversations c
     where c.id = new.conversation_id
       and v_bot in (c.user_a, c.user_b)
  ) then
    raise exception 'Lumi Bot bir bot hesabıdır; bu sohbete mesaj gönderemezsin';
  end if;

  return new;
end; $$;

drop trigger if exists messages_bot_guard on public.messages;
create trigger messages_bot_guard before insert on public.messages
for each row execute function public.guard_bot_dm();

-- ---------- 5) Bot mesajlarını yalnızca kurucu yazabilir ----------
create or replace function public.is_owner() returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from public.user_roles where user_id = auth.uid() and role = 'owner');
$$;
grant execute on function public.is_owner() to authenticated;

-- ---------- 6) Mevcut kullanıcılara bot sohbeti ----------
do $$
declare
  r record;
begin
  for r in select id from public.profiles where coalesce(is_bot, false) = false loop
    begin
      perform public.bot_setup_for_user(r.id);
    exception when others then null;
    end;
  end loop;
end $$;

notify pgrst, 'reload schema';

-- =====================================================================
--  2) BOT YÖNETİMİ — DM, ANKET, DROP GİFT
-- =====================================================================

-- ---------- 2.1) Hedef kullanıcılar ----------
create or replace function public.bot_targets(p_tags text[] default null)
returns setof uuid language sql security definer stable set search_path = public as $$
  select p.id
  from public.profiles p
  where coalesce(p.is_bot, false) = false
    and (
      p_tags is null
      or cardinality(p_tags) = 0
      or exists (select 1 from public.user_tags ut where ut.user_id = p.id and ut.tag = any(p_tags))
      or ('moderator' = any(p_tags) and exists (select 1 from public.user_roles ur where ur.user_id = p.id and ur.role = 'moderator'))
      or ('owner' = any(p_tags) and exists (select 1 from public.user_roles ur where ur.user_id = p.id and ur.role = 'owner'))
    );
$$;

-- ---------- 2.2) Tek kişiye bot mesajı (iç kullanım) ----------
create or replace function public.bot_send_to(p_user uuid, p_body text, p_kind text, p_meta jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_bot uuid := public.bot_id();
  v_conv uuid;
  v_msg uuid;
begin
  v_conv := public.bot_setup_for_user(p_user);
  if v_conv is null then return null; end if;

  insert into public.messages (conversation_id, sender_id, body, kind, meta)
  values (v_conv, v_bot, p_body, coalesce(p_kind, 'text'), p_meta)
  returning id into v_msg;

  update public.conversations set last_message_at = now() where id = v_conv;
  return v_msg;
end; $$;

revoke all on function public.bot_send_to(uuid, text, text, jsonb) from public;

-- ---------- 2.3) DM gönder (herkese / tag'lere / tek kişiye) ----------
create or replace function public.bot_dm(
  p_scope text,
  p_tags text[],
  p_user uuid,
  p_title text,
  p_body text,
  p_image text
) returns integer language plpgsql security definer set search_path = public as $$
declare
  v_target uuid;
  v_count integer := 0;
  v_meta jsonb;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  if coalesce(trim(p_body), '') = '' then raise exception 'Mesaj boş olamaz'; end if;

  v_meta := jsonb_build_object(
    'title', coalesce(nullif(trim(p_title), ''), 'Duyuru'),
    'image', nullif(trim(coalesce(p_image, '')), ''),
    'scope', p_scope
  );

  if p_scope = 'one' then
    if p_user is null then raise exception 'Kişi seçilmedi'; end if;
    perform public.bot_send_to(p_user, p_body, 'dm', v_meta);
    return 1;
  end if;

  if p_scope = 'tags' and (p_tags is null or cardinality(p_tags) = 0) then
    raise exception 'En az bir tag seç';
  end if;

  for v_target in
    select public.bot_targets(case when p_scope = 'tags' then p_tags else null end)
  loop
    perform public.bot_send_to(v_target, p_body, 'dm', v_meta);
    v_count := v_count + 1;
  end loop;

  return v_count;
end; $$;
grant execute on function public.bot_dm(text, text[], uuid, text, text, text) to authenticated;

-- ---------- 2.4) Gönderilen bot mesajlarını listele / sil ----------
create or replace function public.bot_dm_list(p_limit integer default 100)
returns table(
  id uuid,
  kind text,
  body text,
  meta jsonb,
  created_at timestamptz,
  target_username text
) language plpgsql security definer stable set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  return query
    select m.id, m.kind, m.body, m.meta, m.created_at,
           coalesce(p.username, 'bilinmeyen')::text
    from public.messages m
    join public.conversations c on c.id = m.conversation_id
    left join public.profiles p
      on p.id = case when c.user_a = public.bot_id() then c.user_b else c.user_a end
    where m.sender_id = public.bot_id()
      and m.kind <> 'welcome'
    order by m.created_at desc
    limit greatest(1, least(coalesce(p_limit, 100), 300));
end; $$;
grant execute on function public.bot_dm_list(integer) to authenticated;

create or replace function public.bot_delete_messages(p_ids uuid[])
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_count integer;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  delete from public.messages
   where id = any(p_ids)
     and sender_id = public.bot_id()
     and kind <> 'welcome';
  get diagnostics v_count = row_count;
  return v_count;
end; $$;
grant execute on function public.bot_delete_messages(uuid[]) to authenticated;

-- ---------- 2.5) ANKET tabloları ----------
create table if not exists public.bot_surveys (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text,
  images text[] not null default '{}',
  options jsonb not null,
  ends_at timestamptz not null,
  target_tags text[] not null default '{}',
  results_sent boolean not null default false,
  created_by uuid,
  created_at timestamptz not null default now()
);
alter table public.bot_surveys enable row level security;

create table if not exists public.bot_survey_targets (
  survey_id uuid not null references public.bot_surveys (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  primary key (survey_id, user_id)
);
alter table public.bot_survey_targets enable row level security;

create table if not exists public.bot_survey_votes (
  survey_id uuid not null references public.bot_surveys (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  option_index integer not null,
  created_at timestamptz not null default now(),
  primary key (survey_id, user_id)
);
alter table public.bot_survey_votes enable row level security;

-- ---------- 2.6) Anket oluştur ----------
create or replace function public.bot_survey_create(
  p_title text,
  p_body text,
  p_images text[],
  p_options text[],
  p_minutes integer,
  p_tags text[]
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_ends timestamptz;
  v_target uuid;
  v_options jsonb;
  v_images text[] := coalesce(p_images, '{}'::text[]);
  v_minutes integer := greatest(5, least(coalesce(p_minutes, 1440), 20160));
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Anket başlığı boş olamaz'; end if;
  if p_options is null or cardinality(p_options) < 2 then raise exception 'En az 2 seçenek gir'; end if;
  if cardinality(p_options) > 6 then raise exception 'En fazla 6 seçenek girilebilir'; end if;
  if cardinality(v_images) > 3 then raise exception 'En fazla 3 görsel eklenebilir'; end if;
  if exists (select 1 from unnest(p_options) o where coalesce(trim(o), '') = '') then
    raise exception 'Boş seçenek olamaz';
  end if;

  v_ends := now() + make_interval(mins => v_minutes);
  v_options := to_jsonb(p_options);

  insert into public.bot_surveys (title, body, images, options, ends_at, target_tags, created_by)
  values (p_title, nullif(p_body, ''), v_images, v_options, v_ends, coalesce(p_tags, '{}'::text[]), auth.uid())
  returning id into v_id;

  for v_target in
    select public.bot_targets(case when p_tags is null or cardinality(p_tags) = 0 then null else p_tags end)
  loop
    insert into public.bot_survey_targets (survey_id, user_id) values (v_id, v_target)
    on conflict do nothing;

    perform public.bot_send_to(
      v_target,
      coalesce(nullif(trim(p_body), ''), p_title),
      'survey',
      jsonb_build_object(
        'survey_id', v_id,
        'title', p_title,
        'body', coalesce(p_body, ''),
        'images', to_jsonb(v_images),
        'options', v_options,
        'ends_at', v_ends
      )
    );
  end loop;

  return v_id;
end; $$;
grant execute on function public.bot_survey_create(text, text, text[], text[], integer, text[]) to authenticated;

-- ---------- 2.7) Anket durumu + oy ----------
create or replace function public.bot_survey_state(p_survey uuid)
returns jsonb language plpgsql security definer stable set search_path = public as $$
declare
  v_row public.bot_surveys;
  v_counts jsonb;
  v_my integer;
  v_total integer;
begin
  select * into v_row from public.bot_surveys where id = p_survey;
  if not found then return null; end if;

  if not (public.is_owner()
    or exists (select 1 from public.bot_survey_targets t where t.survey_id = p_survey and t.user_id = auth.uid())) then
    raise exception 'Yetkisiz';
  end if;

  select coalesce(jsonb_agg(cnt order by idx), '[]'::jsonb) into v_counts
  from (
    select g.idx, count(v.user_id)::int as cnt
    from generate_series(0, jsonb_array_length(v_row.options) - 1) as g(idx)
    left join public.bot_survey_votes v
      on v.survey_id = v_row.id and v.option_index = g.idx
    group by g.idx
  ) q;

  select option_index into v_my from public.bot_survey_votes
   where survey_id = p_survey and user_id = auth.uid();

  select count(*)::int into v_total from public.bot_survey_votes where survey_id = p_survey;

  return jsonb_build_object(
    'id', v_row.id,
    'title', v_row.title,
    'options', v_row.options,
    'ends_at', v_row.ends_at,
    'counts', v_counts,
    'total', v_total,
    'my_vote', v_my,
    'open', v_row.ends_at > now()
  );
end; $$;
grant execute on function public.bot_survey_state(uuid) to authenticated;

create or replace function public.bot_survey_vote(p_survey uuid, p_option integer)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_row public.bot_surveys;
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısın'; end if;
  select * into v_row from public.bot_surveys where id = p_survey;
  if not found then raise exception 'Anket bulunamadı'; end if;
  if not exists (select 1 from public.bot_survey_targets t where t.survey_id = p_survey and t.user_id = auth.uid()) then
    raise exception 'Bu anket sana gönderilmedi';
  end if;
  if v_row.ends_at <= now() then raise exception 'Anketin süresi doldu'; end if;
  if p_option is null or p_option < 0 or p_option >= jsonb_array_length(v_row.options) then
    raise exception 'Geçersiz seçenek';
  end if;
  if exists (select 1 from public.bot_survey_votes where survey_id = p_survey and user_id = auth.uid()) then
    raise exception 'Bu ankete zaten oy verdin';
  end if;

  insert into public.bot_survey_votes (survey_id, user_id, option_index)
  values (p_survey, auth.uid(), p_option);

  return public.bot_survey_state(p_survey);
end; $$;
grant execute on function public.bot_survey_vote(uuid, integer) to authenticated;

-- ---------- 2.8) Anket sonucu gönderimi ----------
create or replace function public.bot_survey_finalize(p_survey uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_row public.bot_surveys;
  v_target uuid;
  v_counts jsonb;
  v_total integer;
  v_meta jsonb;
  v_sent integer := 0;
begin
  select * into v_row from public.bot_surveys where id = p_survey;
  if not found then return 0; end if;
  if v_row.results_sent then return 0; end if;
  if v_row.ends_at > now() then return 0; end if;

  select coalesce(jsonb_agg(cnt order by idx), '[]'::jsonb) into v_counts
  from (
    select g.idx, count(v.user_id)::int as cnt
    from generate_series(0, jsonb_array_length(v_row.options) - 1) as g(idx)
    left join public.bot_survey_votes v
      on v.survey_id = v_row.id and v.option_index = g.idx
    group by g.idx
  ) q;

  select count(*)::int into v_total from public.bot_survey_votes where survey_id = p_survey;

  v_meta := jsonb_build_object(
    'survey_id', v_row.id,
    'title', v_row.title,
    'options', v_row.options,
    'counts', v_counts,
    'total', v_total,
    'ends_at', v_row.ends_at
  );

  for v_target in select user_id from public.bot_survey_targets where survey_id = p_survey loop
    perform public.bot_send_to(
      v_target,
      'Anket sonuçlandı: ' || v_row.title,
      'survey_result',
      v_meta
    );
    v_sent := v_sent + 1;
  end loop;

  update public.bot_surveys set results_sent = true where id = p_survey;
  return v_sent;
end; $$;
grant execute on function public.bot_survey_finalize(uuid) to authenticated;

create or replace function public.bot_survey_sync()
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_row record;
  v_total integer := 0;
begin
  for v_row in
    select id from public.bot_surveys
     where results_sent = false and ends_at <= now()
     order by ends_at
     limit 25
  loop
    v_total := v_total + public.bot_survey_finalize(v_row.id);
  end loop;
  return v_total;
end; $$;
grant execute on function public.bot_survey_sync() to authenticated;

-- ---------- 2.9) Anket analizi (kurucu) ----------
create or replace function public.bot_survey_report(p_survey uuid)
returns jsonb language plpgsql security definer stable set search_path = public as $$
declare
  v_row public.bot_surveys;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  select * into v_row from public.bot_surveys where id = p_survey;
  if not found then return null; end if;

  return jsonb_build_object(
    'id', v_row.id,
    'title', v_row.title,
    'body', v_row.body,
    'images', to_jsonb(v_row.images),
    'options', v_row.options,
    'ends_at', v_row.ends_at,
    'results_sent', v_row.results_sent,
    'targets', (select count(*)::int from public.bot_survey_targets t where t.survey_id = v_row.id),
    'voters', coalesce((
      select jsonb_agg(jsonb_build_object(
        'user_id', v.user_id,
        'username', p.username,
        'option_index', v.option_index,
        'tags', coalesce((select jsonb_agg(ut.tag) from public.user_tags ut where ut.user_id = v.user_id), '[]'::jsonb),
        'role', (select ur.role from public.user_roles ur where ur.user_id = v.user_id),
        'at', v.created_at
      ) order by v.created_at)
      from public.bot_survey_votes v
      join public.profiles p on p.id = v.user_id
      where v.survey_id = v_row.id
    ), '[]'::jsonb)
  );
end; $$;
grant execute on function public.bot_survey_report(uuid) to authenticated;

create or replace function public.bot_surveys_list()
returns table(
  id uuid,
  title text,
  ends_at timestamptz,
  results_sent boolean,
  targets integer,
  votes integer,
  created_at timestamptz
) language plpgsql security definer stable set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  return query
    select s.id, s.title, s.ends_at, s.results_sent,
           (select count(*)::int from public.bot_survey_targets t where t.survey_id = s.id),
           (select count(*)::int from public.bot_survey_votes v where v.survey_id = s.id),
           s.created_at
    from public.bot_surveys s
    order by s.created_at desc
    limit 100;
end; $$;
grant execute on function public.bot_surveys_list() to authenticated;

create or replace function public.bot_survey_delete(p_survey uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  delete from public.messages
   where sender_id = public.bot_id()
     and kind in ('survey', 'survey_result')
     and meta ->> 'survey_id' = p_survey::text;
  delete from public.bot_surveys where id = p_survey;
end; $$;
grant execute on function public.bot_survey_delete(uuid) to authenticated;

-- ---------- 2.10) DROP GİFT ----------
create table if not exists public.bot_gifts (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text,
  reward jsonb not null default '{}'::jsonb,
  winners integer not null default 1,
  remaining integer not null default 1,
  created_by uuid,
  created_at timestamptz not null default now()
);
alter table public.bot_gifts enable row level security;

create table if not exists public.bot_gift_claims (
  gift_id uuid not null references public.bot_gifts (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  won boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (gift_id, user_id)
);
alter table public.bot_gift_claims enable row level security;

create or replace function public.bot_gift_create(
  p_title text,
  p_body text,
  p_winners integer,
  p_reward jsonb
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_winners integer := greatest(1, least(coalesce(p_winners, 1), 5000));
  v_target uuid;
  v_meta jsonb;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Başlık boş olamaz'; end if;

  insert into public.bot_gifts (title, body, reward, winners, remaining, created_by)
  values (p_title, coalesce(p_body, ''), coalesce(p_reward, '{}'::jsonb), v_winners, v_winners, auth.uid())
  returning id into v_id;

  v_meta := jsonb_build_object(
    'gift_id', v_id,
    'title', p_title,
    'body', coalesce(p_body, ''),
    'reward', coalesce(p_reward, '{}'::jsonb),
    'winners', v_winners,
    'remaining', v_winners
  );

  for v_target in select public.bot_targets(null) loop
    perform public.bot_send_to(v_target, coalesce(nullif(trim(p_body), ''), p_title), 'gift', v_meta);
  end loop;

  return v_id;
end; $$;
grant execute on function public.bot_gift_create(text, text, integer, jsonb) to authenticated;

create or replace function public.bot_gift_state(p_gift uuid)
returns jsonb language plpgsql security definer stable set search_path = public as $$
declare
  v_row public.bot_gifts;
  v_claim public.bot_gift_claims;
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısın'; end if;
  select * into v_row from public.bot_gifts where id = p_gift;
  if not found then return null; end if;

  select * into v_claim from public.bot_gift_claims
   where gift_id = p_gift and user_id = auth.uid();

  return jsonb_build_object(
    'id', v_row.id,
    'title', v_row.title,
    'body', v_row.body,
    'reward', v_row.reward,
    'winners', v_row.winners,
    'remaining', v_row.remaining,
    'claimed', found,
    'won', coalesce(v_claim.won, false)
  );
end; $$;
grant execute on function public.bot_gift_state(uuid) to authenticated;

create or replace function public.bot_gift_claim(p_gift uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_row public.bot_gifts;
  v_claim public.bot_gift_claims;
  v_frame text;
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'Giriş yapmalısın'; end if;

  select * into v_row from public.bot_gifts where id = p_gift for update;
  if not found then return jsonb_build_object('result', 'missing', 'remaining', 0); end if;

  select * into v_claim from public.bot_gift_claims where gift_id = p_gift and user_id = v_uid;
  if found then
    return jsonb_build_object(
      'result', case when v_claim.won then 'won' else 'lost' end,
      'remaining', v_row.remaining,
      'repeat', true
    );
  end if;

  if v_row.remaining <= 0 then
    insert into public.bot_gift_claims (gift_id, user_id, won) values (p_gift, v_uid, false)
    on conflict do nothing;
    return jsonb_build_object('result', 'lost', 'remaining', 0);
  end if;

  update public.bot_gifts set remaining = remaining - 1 where id = p_gift;

  insert into public.bot_gift_claims (gift_id, user_id, won) values (p_gift, v_uid, true)
  on conflict do nothing;

  if coalesce((v_row.reward ->> 'vip')::boolean, false) then
    insert into public.user_tags (user_id, tag, granted_by) values (v_uid, 'vip', public.bot_id())
    on conflict do nothing;
  end if;
  if coalesce((v_row.reward ->> 'premium')::boolean, false) then
    insert into public.user_tags (user_id, tag, granted_by) values (v_uid, 'premium', public.bot_id())
    on conflict do nothing;
  end if;
  if coalesce((v_row.reward ->> 'moderator')::boolean, false) then
    insert into public.user_roles (user_id, role, granted_by) values (v_uid, 'moderator', public.bot_id())
    on conflict (user_id) do nothing;
  end if;

  for v_frame in select jsonb_array_elements_text(coalesce(v_row.reward -> 'frames', '[]'::jsonb)) loop
    if v_frame in ('verified_seller', 'vip', 'premium', 'moderator') then
      insert into public.user_frames (user_id, frame, granted_by) values (v_uid, v_frame, public.bot_id())
      on conflict do nothing;
    end if;
  end loop;

  return jsonb_build_object('result', 'won', 'remaining', v_row.remaining - 1);
end; $$;
grant execute on function public.bot_gift_claim(uuid) to authenticated;

create or replace function public.bot_gifts_list()
returns table(
  id uuid,
  title text,
  body text,
  reward jsonb,
  winners integer,
  remaining integer,
  claims integer,
  created_at timestamptz
) language plpgsql security definer stable set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  return query
    select g.id, g.title, g.body, g.reward, g.winners, g.remaining,
           (select count(*)::int from public.bot_gift_claims c where c.gift_id = g.id and c.won),
           g.created_at
    from public.bot_gifts g
    order by g.created_at desc
    limit 100;
end; $$;
grant execute on function public.bot_gifts_list() to authenticated;

create or replace function public.bot_gift_delete(p_gift uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  delete from public.messages
   where sender_id = public.bot_id()
     and kind = 'gift'
     and meta ->> 'gift_id' = p_gift::text;
  delete from public.bot_gifts where id = p_gift;
end; $$;
grant execute on function public.bot_gift_delete(uuid) to authenticated;

notify pgrst, 'reload schema';

-- =====================================================================
--  LUMI BOT — GÜNCELLEME 2
--  - Zengin metin (HTML) desteği
--  - DM mesajlarını "kampanya" olarak gruplama ve herkesten silme
--  Supabase > SQL Editor'e yapıştırıp bir kez çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

-- ---------- 0) Çerçeve kısıtı: tüm çerçeve slug'ları ----------
alter table public.user_frames drop constraint if exists user_frames_frame_check;
alter table public.user_frames add constraint user_frames_frame_check
  check (frame ~ '^[a-z0-9_]{2,40}$');

-- ---------- 1) HTML -> düz metin ----------
create or replace function public.bot_strip_html(p_html text)
returns text language sql immutable as $$
  select nullif(
    btrim(
      replace(
        replace(
          replace(
            replace(
              regexp_replace(
                regexp_replace(
                  coalesce(p_html, ''),
                  '<br\s*/?>|</p>|</div>|</li>',
                  chr(10),
                  'gi'
                ),
                '<[^>]*>',
                '',
                'g'
              ),
              '&nbsp;',
              ' '
            ),
            '&amp;',
            '&'
          ),
          '&lt;',
          '<'
        ),
        '&gt;',
        '>'
      ),
      E' \n\t\r'
    ),
    ''
  )
$$;

-- ---------- 2) DM: kampanya kimliği + HTML ----------
create or replace function public.bot_dm(
  p_scope text,
  p_tags text[],
  p_user uuid,
  p_title text,
  p_body text,
  p_image text
) returns integer language plpgsql security definer set search_path = public as $$
declare
  v_target uuid;
  v_count integer := 0;
  v_meta jsonb;
  v_plain text;
  v_broadcast uuid := gen_random_uuid();
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  v_plain := public.bot_strip_html(p_body);
  if coalesce(v_plain, '') = '' then raise exception 'Mesaj boş olamaz'; end if;

  v_meta := jsonb_build_object(
    'title', coalesce(nullif(trim(p_title), ''), 'Duyuru'),
    'image', nullif(trim(coalesce(p_image, '')), ''),
    'scope', p_scope,
    'broadcast_id', v_broadcast,
    'html', p_body
  );

  if p_scope = 'one' then
    if p_user is null then raise exception 'Kişi seçilmedi'; end if;
    perform public.bot_send_to(p_user, left(v_plain, 3900), 'dm', v_meta);
    return 1;
  end if;

  if p_scope = 'tags' and (p_tags is null or cardinality(p_tags) = 0) then
    raise exception 'En az bir tag seç';
  end if;

  for v_target in
    select public.bot_targets(case when p_scope = 'tags' then p_tags else null end)
  loop
    perform public.bot_send_to(v_target, left(v_plain, 3900), 'dm', v_meta);
    v_count := v_count + 1;
  end loop;

  return v_count;
end; $$;
grant execute on function public.bot_dm(text, text[], uuid, text, text, text) to authenticated;

-- ---------- 3) Anket: HTML açıklama ----------
create or replace function public.bot_survey_create(
  p_title text,
  p_body text,
  p_images text[],
  p_options text[],
  p_minutes integer,
  p_tags text[]
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_ends timestamptz;
  v_target uuid;
  v_options jsonb;
  v_images text[] := coalesce(p_images, '{}'::text[]);
  v_minutes integer := greatest(5, least(coalesce(p_minutes, 1440), 20160));
  v_plain text;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Anket başlığı boş olamaz'; end if;
  if p_options is null or cardinality(p_options) < 2 then raise exception 'En az 2 seçenek gir'; end if;
  if cardinality(p_options) > 6 then raise exception 'En fazla 6 seçenek girilebilir'; end if;
  if cardinality(v_images) > 3 then raise exception 'En fazla 3 görsel eklenebilir'; end if;
  if exists (select 1 from unnest(p_options) o where coalesce(trim(o), '') = '') then
    raise exception 'Boş seçenek olamaz';
  end if;

  v_plain := public.bot_strip_html(p_body);
  v_ends := now() + make_interval(mins => v_minutes);
  v_options := to_jsonb(p_options);

  insert into public.bot_surveys (title, body, images, options, ends_at, target_tags, created_by)
  values (p_title, v_plain, v_images, v_options, v_ends, coalesce(p_tags, '{}'::text[]), auth.uid())
  returning id into v_id;

  for v_target in
    select public.bot_targets(case when p_tags is null or cardinality(p_tags) = 0 then null else p_tags end)
  loop
    insert into public.bot_survey_targets (survey_id, user_id) values (v_id, v_target)
    on conflict do nothing;

    perform public.bot_send_to(
      v_target,
      coalesce(nullif(v_plain, ''), p_title),
      'survey',
      jsonb_build_object(
        'survey_id', v_id,
        'title', p_title,
        'body', coalesce(v_plain, ''),
        'html', coalesce(p_body, ''),
        'images', to_jsonb(v_images),
        'options', v_options,
        'ends_at', v_ends
      )
    );
  end loop;

  return v_id;
end; $$;
grant execute on function public.bot_survey_create(text, text, text[], text[], integer, text[]) to authenticated;

-- ---------- 4) Drop Gift: HTML açıklama ----------
drop function if exists public.bot_gift_create(text, text, integer, jsonb);
create or replace function public.bot_gift_create(
  p_title text,
  p_body text,
  p_winners integer,
  p_reward jsonb,
  p_image text
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_winners integer := greatest(1, least(coalesce(p_winners, 1), 5000));
  v_target uuid;
  v_meta jsonb;
  v_plain text;
  v_image text;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Başlık boş olamaz'; end if;

  v_plain := public.bot_strip_html(p_body);
  v_image := nullif(trim(coalesce(p_image, '')), '');

  insert into public.bot_gifts (title, body, reward, winners, remaining, created_by)
  values (p_title, coalesce(v_plain, ''), coalesce(p_reward, '{}'::jsonb), v_winners, v_winners, auth.uid())
  returning id into v_id;

  v_meta := jsonb_build_object(
    'gift_id', v_id,
    'title', p_title,
    'body', coalesce(v_plain, ''),
    'html', coalesce(p_body, ''),
    'image', v_image,
    'reward', coalesce(p_reward, '{}'::jsonb),
    'winners', v_winners,
    'remaining', v_winners
  );

  for v_target in select public.bot_targets(null) loop
    perform public.bot_send_to(
      v_target,
      coalesce(nullif(v_plain, ''), p_title),
      'gift',
      v_meta
    );
  end loop;

  return v_id;
end; $$;
grant execute on function public.bot_gift_create(text, text, integer, jsonb, text) to authenticated;

-- ---------- 5) Kampanya listesi (herkese gönderilen tek tek değil) ----------
drop function if exists public.bot_campaigns_list();
create or replace function public.bot_campaigns_list()
returns table(
  broadcast text,
  kind text,
  title text,
  body text,
  recipients integer,
  created_at timestamptz
) language plpgsql security definer stable set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  return query
    with rows as (
      select
        m.id,
        m.kind,
        m.body,
        m.meta,
        m.created_at,
        case
          when m.meta ? 'broadcast_id' then 'dm:' || (m.meta ->> 'broadcast_id')
          when m.meta ? 'survey_id' then 'survey:' || (m.meta ->> 'survey_id')
          when m.meta ? 'gift_id' then 'gift:' || (m.meta ->> 'gift_id')
          else 'msg:' || m.id::text
        end as bkey
      from public.messages m
      where m.sender_id = public.bot_id()
        and m.kind in ('dm', 'survey', 'gift')
    )
    select
      r.bkey as broadcast,
      min(r.kind)::text as kind,
      coalesce(max(r.meta ->> 'title'), '')::text as title,
      min(r.body)::text as body,
      count(*)::int as recipients,
      min(r.created_at) as created_at
    from rows r
    group by r.bkey
    order by min(r.created_at) desc
    limit 100;
end; $$;
grant execute on function public.bot_campaigns_list() to authenticated;

-- ---------- 6) Kampanyayı herkesten sil ----------
create or replace function public.bot_delete_broadcast(p_key text)
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_count integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  if p_key like 'dm:%' then
    delete from public.messages
     where sender_id = public.bot_id()
       and meta ->> 'broadcast_id' = substring(p_key from 4);
    get diagnostics v_count = row_count;
    return v_count;
  end if;

  if p_key like 'survey:%' then
    v_id := substring(p_key from 8)::uuid;
    perform public.bot_survey_delete(v_id);
    return 1;
  end if;

  if p_key like 'gift:%' then
    v_id := substring(p_key from 6)::uuid;
    perform public.bot_gift_delete(v_id);
    return 1;
  end if;

  if p_key like 'msg:%' then
    delete from public.messages
     where sender_id = public.bot_id()
       and id = substring(p_key from 5)::uuid;
    get diagnostics v_count = row_count;
    return v_count;
  end if;

  return 0;
end; $$;
grant execute on function public.bot_delete_broadcast(text) to authenticated;


-- ---------- 7) Bot profili korumalı (panelden düzenleme / ban / silme yok) ----------
create or replace function public.protect_bot_profile()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coalesce(old.is_bot, false) and auth.uid() is not null then
    if new.username is distinct from old.username
       or new.email is distinct from old.email
       or new.sales_count is distinct from old.sales_count
       or new.banned is distinct from old.banned
       or new.banned_until is distinct from old.banned_until
       or new.ban_reason is distinct from old.ban_reason
       or new.verified_seller is distinct from old.verified_seller
       or new.staff_tag is distinct from old.staff_tag
       or new.rating is distinct from old.rating
       or new.review_count is distinct from old.review_count
       or new.avatar_url is distinct from old.avatar_url
    then
      raise exception 'Lumi Bot sistem hesabıdır; bilgileri değiştirilemez';
    end if;
  end if;
  return new;
end; $$;

drop trigger if exists profiles_protect_bot on public.profiles;
create trigger profiles_protect_bot before update on public.profiles
for each row execute function public.protect_bot_profile();

create or replace function public.protect_bot_delete()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coalesce(old.is_bot, false) and auth.uid() is not null then
    raise exception 'Lumi Bot sistem hesabıdır; silinemez';
  end if;
  return old;
end; $$;

drop trigger if exists profiles_protect_bot_delete on public.profiles;
create trigger profiles_protect_bot_delete before delete on public.profiles
for each row execute function public.protect_bot_delete();


-- ---------- 8) Drop Gift yakalama (tüm çerçeveler) ----------
create or replace function public.bot_gift_claim(p_gift uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_row public.bot_gifts;
  v_claim public.bot_gift_claims;
  v_frame text;
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'Giriş yapmalısın'; end if;

  select * into v_row from public.bot_gifts where id = p_gift for update;
  if not found then return jsonb_build_object('result', 'missing', 'remaining', 0); end if;

  select * into v_claim from public.bot_gift_claims where gift_id = p_gift and user_id = v_uid;
  if found then
    return jsonb_build_object(
      'result', case when v_claim.won then 'won' else 'lost' end,
      'remaining', v_row.remaining,
      'repeat', true
    );
  end if;

  if v_row.remaining <= 0 then
    insert into public.bot_gift_claims (gift_id, user_id, won) values (p_gift, v_uid, false)
    on conflict do nothing;
    return jsonb_build_object('result', 'lost', 'remaining', 0);
  end if;

  update public.bot_gifts set remaining = remaining - 1 where id = p_gift;

  insert into public.bot_gift_claims (gift_id, user_id, won) values (p_gift, v_uid, true)
  on conflict do nothing;

  if coalesce((v_row.reward ->> 'vip')::boolean, false) then
    insert into public.user_tags (user_id, tag, granted_by) values (v_uid, 'vip', public.bot_id())
    on conflict do nothing;
  end if;
  if coalesce((v_row.reward ->> 'premium')::boolean, false) then
    insert into public.user_tags (user_id, tag, granted_by) values (v_uid, 'premium', public.bot_id())
    on conflict do nothing;
  end if;
  if coalesce((v_row.reward ->> 'moderator')::boolean, false) then
    insert into public.user_roles (user_id, role, granted_by) values (v_uid, 'moderator', public.bot_id())
    on conflict (user_id) do nothing;
  end if;

  for v_frame in select jsonb_array_elements_text(coalesce(v_row.reward -> 'frames', '[]'::jsonb)) loop
    if v_frame ~ '^[a-z0-9_]{2,40}$' then
      insert into public.user_frames (user_id, frame, granted_by) values (v_uid, v_frame, public.bot_id())
      on conflict do nothing;
    end if;
  end loop;

  return jsonb_build_object('result', 'won', 'remaining', v_row.remaining - 1);
end; $$;
grant execute on function public.bot_gift_claim(uuid) to authenticated;

-- ---------- 9) Bot profili düzenleme (kurucu) ----------
create or replace function public.bot_profile_update(
  p_username text,
  p_avatar text,
  p_bio text
) returns void language plpgsql security definer set search_path = public as $$
declare
  v_name text;
  v_avatar text;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  v_name := lower(trim(coalesce(p_username, '')));
  v_name := regexp_replace(v_name, '\s+', '_', 'g');
  v_name := regexp_replace(v_name, '[^a-z0-9_.]', '', 'g');

  if length(v_name) < 3 or length(v_name) > 20 then
    raise exception 'Kullanıcı adı 3-20 karakter olmalı';
  end if;
  if exists (select 1 from public.profiles where username = v_name and id <> public.bot_id()) then
    raise exception 'Bu kullanıcı adı başkası tarafından kullanılıyor';
  end if;

  v_avatar := nullif(trim(coalesce(p_avatar, '')), '');

  perform set_config('app.bot_admin', 'on', true);

  update public.profiles
     set username = v_name,
         avatar_url = coalesce(v_avatar, avatar_url),
         bio = nullif(p_bio, '')
   where id = public.bot_id();

  perform set_config('app.bot_admin', 'off', true);
end; $$;
grant execute on function public.bot_profile_update(text, text, text) to authenticated;

-- ---------- 10) Koruma: yalnızca bot_profile_update izinli ----------
create or replace function public.protect_bot_profile()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if coalesce(old.is_bot, false)
     and auth.uid() is not null
     and coalesce(current_setting('app.bot_admin', true), 'off') <> 'on' then
    if new.username is distinct from old.username
       or new.email is distinct from old.email
       or new.sales_count is distinct from old.sales_count
       or new.banned is distinct from old.banned
       or new.banned_until is distinct from old.banned_until
       or new.ban_reason is distinct from old.ban_reason
       or new.verified_seller is distinct from old.verified_seller
       or new.staff_tag is distinct from old.staff_tag
       or new.rating is distinct from old.rating
       or new.review_count is distinct from old.review_count
       or new.avatar_url is distinct from old.avatar_url
       or new.bio is distinct from old.bio
    then
      raise exception 'Lumi Bot sistem hesabıdır; bilgileri değiştirilemez';
    end if;
  end if;
  return new;
end; $$;

drop trigger if exists profiles_protect_bot on public.profiles;
create trigger profiles_protect_bot before update on public.profiles
for each row execute function public.protect_bot_profile();

notify pgrst, 'reload schema';

-- =====================================================================
--  LUMI BOT — GÜNCELLEME 4
--  - Drop Gift kazananlar listesi
--  - Zamanlanmış gönderim (DM / anket / drop gift)
--  - DM'de butonlu link (renk + yazı + adres)
--  - Kampanya okunma sayısı
--  - Botu sohbet listesinin en üstüne sabitleme
--  - Soru Sor (serbest cevaplı soru + süre bitince bot mesajı)
--  Supabase > SQL Editor'e yapıştırıp bir kez çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

-- ---------- 1) Ayarlar ve zamanlanmış gönderim tabloları ----------
create table if not exists public.bot_settings (
  key text primary key,
  value jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.bot_settings enable row level security;

create table if not exists public.bot_scheduled (
  id uuid primary key default gen_random_uuid(),
  kind text not null,
  payload jsonb not null,
  run_at timestamptz not null,
  created_by uuid,
  created_at timestamptz not null default now()
);
alter table public.bot_scheduled enable row level security;
create index if not exists bot_scheduled_run_idx on public.bot_scheduled (run_at);

-- ---------- 2) Sabitleme ----------
create or replace function public.bot_pin_get()
returns boolean language sql security definer stable set search_path = public as $$
  select coalesce((select value = 'true'::jsonb from public.bot_settings where key = 'pinned'), false);
$$;
grant execute on function public.bot_pin_get() to authenticated;

create or replace function public.bot_pin_set(p_pinned boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  insert into public.bot_settings (key, value, updated_at)
  values ('pinned', to_jsonb(coalesce(p_pinned, false)), now())
  on conflict (key) do update set value = excluded.value, updated_at = now();
end; $$;
grant execute on function public.bot_pin_set(boolean) to authenticated;

-- ---------- 3) DM: buton + zamanlama ----------
drop function if exists public.bot_dm(text, text[], uuid, text, text, text);
create or replace function public.bot_dm(
  p_scope text,
  p_tags text[],
  p_user uuid,
  p_title text,
  p_body text,
  p_image text,
  p_button jsonb,
  p_schedule_at timestamptz
) returns integer language plpgsql security definer set search_path = public as $$
declare
  v_target uuid;
  v_count integer := 0;
  v_meta jsonb;
  v_plain text;
  v_broadcast uuid := gen_random_uuid();
  v_button jsonb;
begin
  if not public.is_owner()
     and coalesce(current_setting('app.bot_worker', true), 'off') <> 'on' then
    raise exception 'Bu işlem yalnızca kurucuya açık';
  end if;

  v_plain := public.bot_strip_html(p_body);
  v_button := case
    when p_button is null then null
    when coalesce(trim(p_button ->> 'label'), '') = '' then null
    when coalesce(trim(p_button ->> 'url'), '') = '' then null
    else p_button
  end;

  if coalesce(v_plain, '') = '' and v_button is null then
    raise exception 'Mesaj ya da buton gerekli';
  end if;

  if p_schedule_at is not null and p_schedule_at > now() + interval '30 seconds' then
    insert into public.bot_scheduled (kind, payload, run_at, created_by)
    values (
      'dm',
      jsonb_build_object(
        'scope', p_scope,
        'tags', to_jsonb(coalesce(p_tags, '{}'::text[])),
        'user', p_user,
        'title', p_title,
        'body', p_body,
        'image', p_image,
        'button', v_button
      ),
      p_schedule_at,
      auth.uid()
    );
    return -1;
  end if;

  v_meta := jsonb_build_object(
    'title', coalesce(nullif(trim(p_title), ''), 'Duyuru'),
    'image', nullif(trim(coalesce(p_image, '')), ''),
    'scope', p_scope,
    'broadcast_id', v_broadcast,
    'html', p_body,
    'button', v_button
  );

  if p_scope = 'one' then
    if p_user is null then raise exception 'Kişi seçilmedi'; end if;
    perform public.bot_send_to(p_user, coalesce(nullif(left(v_plain, 3900), ''), 'Duyuru'), 'dm', v_meta);
    return 1;
  end if;

  if p_scope = 'tags' and (p_tags is null or cardinality(p_tags) = 0) then
    raise exception 'En az bir tag seç';
  end if;

  for v_target in
    select public.bot_targets(case when p_scope = 'tags' then p_tags else null end)
  loop
    perform public.bot_send_to(v_target, coalesce(nullif(left(v_plain, 3900), ''), 'Duyuru'), 'dm', v_meta);
    v_count := v_count + 1;
  end loop;

  return v_count;
end; $$;
grant execute on function public.bot_dm(text, text[], uuid, text, text, text, jsonb, timestamptz) to authenticated;

-- ---------- 4) Anket: zamanlama ----------
drop function if exists public.bot_survey_create(text, text, text[], text[], integer, text[]);
create or replace function public.bot_survey_create(
  p_title text,
  p_body text,
  p_images text[],
  p_options text[],
  p_minutes integer,
  p_tags text[],
  p_schedule_at timestamptz
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_ends timestamptz;
  v_target uuid;
  v_options jsonb;
  v_images text[] := coalesce(p_images, '{}'::text[]);
  v_minutes integer := greatest(5, least(coalesce(p_minutes, 1440), 20160));
  v_plain text;
begin
  if not public.is_owner()
     and coalesce(current_setting('app.bot_worker', true), 'off') <> 'on' then
    raise exception 'Bu işlem yalnızca kurucuya açık';
  end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Anket başlığı boş olamaz'; end if;
  if p_options is null or cardinality(p_options) < 2 then raise exception 'En az 2 seçenek gir'; end if;
  if cardinality(p_options) > 6 then raise exception 'En fazla 6 seçenek girilebilir'; end if;
  if cardinality(v_images) > 3 then raise exception 'En fazla 3 görsel eklenebilir'; end if;
  if exists (select 1 from unnest(p_options) o where coalesce(trim(o), '') = '') then
    raise exception 'Boş seçenek olamaz';
  end if;

  if p_schedule_at is not null and p_schedule_at > now() + interval '30 seconds' then
    insert into public.bot_scheduled (kind, payload, run_at, created_by)
    values (
      'survey',
      jsonb_build_object(
        'title', p_title,
        'body', p_body,
        'images', to_jsonb(v_images),
        'options', to_jsonb(p_options),
        'minutes', v_minutes,
        'tags', to_jsonb(coalesce(p_tags, '{}'::text[]))
      ),
      p_schedule_at,
      auth.uid()
    );
    return '00000000-0000-0000-0000-000000000001'::uuid;
  end if;

  v_plain := public.bot_strip_html(p_body);
  v_ends := now() + make_interval(mins => v_minutes);
  v_options := to_jsonb(p_options);

  insert into public.bot_surveys (title, body, images, options, ends_at, target_tags, created_by)
  values (p_title, v_plain, v_images, v_options, v_ends, coalesce(p_tags, '{}'::text[]), auth.uid())
  returning id into v_id;

  for v_target in
    select public.bot_targets(case when p_tags is null or cardinality(p_tags) = 0 then null else p_tags end)
  loop
    insert into public.bot_survey_targets (survey_id, user_id) values (v_id, v_target)
    on conflict do nothing;

    perform public.bot_send_to(
      v_target,
      coalesce(nullif(v_plain, ''), p_title),
      'survey',
      jsonb_build_object(
        'survey_id', v_id,
        'title', p_title,
        'body', coalesce(v_plain, ''),
        'html', coalesce(p_body, ''),
        'images', to_jsonb(v_images),
        'options', v_options,
        'ends_at', v_ends
      )
    );
  end loop;

  return v_id;
end; $$;
grant execute on function public.bot_survey_create(text, text, text[], text[], integer, text[], timestamptz) to authenticated;

-- ---------- 5) Drop Gift: zamanlama ----------
drop function if exists public.bot_gift_create(text, text, integer, jsonb, text);
create or replace function public.bot_gift_create(
  p_title text,
  p_body text,
  p_winners integer,
  p_reward jsonb,
  p_image text,
  p_schedule_at timestamptz
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_winners integer := greatest(1, least(coalesce(p_winners, 1), 5000));
  v_target uuid;
  v_meta jsonb;
  v_plain text;
  v_image text;
begin
  if not public.is_owner()
     and coalesce(current_setting('app.bot_worker', true), 'off') <> 'on' then
    raise exception 'Bu işlem yalnızca kurucuya açık';
  end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Başlık boş olamaz'; end if;

  v_plain := public.bot_strip_html(p_body);
  v_image := nullif(trim(coalesce(p_image, '')), '');

  if p_schedule_at is not null and p_schedule_at > now() + interval '30 seconds' then
    insert into public.bot_scheduled (kind, payload, run_at, created_by)
    values (
      'gift',
      jsonb_build_object(
        'title', p_title,
        'body', p_body,
        'winners', v_winners,
        'reward', coalesce(p_reward, '{}'::jsonb),
        'image', v_image
      ),
      p_schedule_at,
      auth.uid()
    );
    return '00000000-0000-0000-0000-000000000001'::uuid;
  end if;

  insert into public.bot_gifts (title, body, reward, winners, remaining, created_by)
  values (p_title, coalesce(v_plain, ''), coalesce(p_reward, '{}'::jsonb), v_winners, v_winners, auth.uid())
  returning id into v_id;

  v_meta := jsonb_build_object(
    'gift_id', v_id,
    'title', p_title,
    'body', coalesce(v_plain, ''),
    'html', coalesce(p_body, ''),
    'image', v_image,
    'reward', coalesce(p_reward, '{}'::jsonb),
    'winners', v_winners,
    'remaining', v_winners
  );

  for v_target in select public.bot_targets(null) loop
    perform public.bot_send_to(
      v_target,
      coalesce(nullif(v_plain, ''), p_title),
      'gift',
      v_meta
    );
  end loop;

  return v_id;
end; $$;
grant execute on function public.bot_gift_create(text, text, integer, jsonb, text, timestamptz) to authenticated;

-- ---------- 6) Zamanlanmış gönderimleri çalıştır ----------
create or replace function public.bot_run_scheduled()
returns integer language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_tags text[];
  v_images text[];
  v_options text[];
  v_count integer := 0;
begin
  if auth.uid() is null then return 0; end if;

  for r in
    select * from public.bot_scheduled
     where run_at <= now()
     order by run_at
     limit 20
     for update skip locked
  loop
    v_tags := array(select jsonb_array_elements_text(coalesce(r.payload -> 'tags', '[]'::jsonb)));
    v_images := array(select jsonb_array_elements_text(coalesce(r.payload -> 'images', '[]'::jsonb)));
    v_options := array(select jsonb_array_elements_text(coalesce(r.payload -> 'options', '[]'::jsonb)));

    perform set_config('app.bot_worker', 'on', true);
    begin
      if r.kind = 'dm' then
        perform public.bot_dm(
          r.payload ->> 'scope',
          v_tags,
          nullif(r.payload ->> 'user', '')::uuid,
          r.payload ->> 'title',
          r.payload ->> 'body',
          r.payload ->> 'image',
          r.payload -> 'button',
          null
        );
      elsif r.kind = 'survey' then
        perform public.bot_survey_create(
          r.payload ->> 'title',
          r.payload ->> 'body',
          v_images,
          v_options,
          coalesce((r.payload ->> 'minutes')::int, 1440),
          v_tags,
          null
        );
      elsif r.kind = 'gift' then
        perform public.bot_gift_create(
          r.payload ->> 'title',
          r.payload ->> 'body',
          coalesce((r.payload ->> 'winners')::int, 1),
          coalesce(r.payload -> 'reward', '{}'::jsonb),
          r.payload ->> 'image',
          null
        );
      end if;

      delete from public.bot_scheduled where id = r.id;
      v_count := v_count + 1;
    exception when others then
      update public.bot_scheduled set run_at = now() + interval '10 minutes' where id = r.id;
    end;
    perform set_config('app.bot_worker', 'off', true);
  end loop;

  return v_count;
end; $$;
grant execute on function public.bot_run_scheduled() to authenticated;

-- ---------- 7) Kampanya listesi: okunma sayısı ----------
drop function if exists public.bot_campaigns_list();
create or replace function public.bot_campaigns_list()
returns table(
  broadcast text,
  kind text,
  title text,
  body text,
  recipients integer,
  reads integer,
  created_at timestamptz
) language plpgsql security definer stable set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  return query
    with rows as (
      select
        m.id,
        m.kind,
        m.body,
        m.meta,
        m.read_at,
        m.created_at,
        case
          when m.meta ? 'broadcast_id' then 'dm:' || (m.meta ->> 'broadcast_id')
          when m.meta ? 'survey_id' then 'survey:' || (m.meta ->> 'survey_id')
          when m.meta ? 'gift_id' then 'gift:' || (m.meta ->> 'gift_id')
          else 'msg:' || m.id::text
        end as bkey
      from public.messages m
      where m.sender_id = public.bot_id()
        and m.kind in ('dm', 'survey', 'gift')
    )
    select
      r.bkey as broadcast,
      min(r.kind)::text as kind,
      coalesce(max(r.meta ->> 'title'), '')::text as title,
      min(r.body)::text as body,
      count(*)::int as recipients,
      count(r.read_at)::int as reads,
      min(r.created_at) as created_at
    from rows r
    group by r.bkey
    order by min(r.created_at) desc
    limit 100;
end; $$;
grant execute on function public.bot_campaigns_list() to authenticated;

-- ---------- 8) Drop Gift kazananları ----------
create or replace function public.bot_gift_winners(p_gift uuid)
returns table(username text, won boolean, at timestamptz)
language plpgsql security definer stable set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  return query
    select coalesce(p.username, 'bilinmeyen')::text, c.won, c.created_at
    from public.bot_gift_claims c
    left join public.profiles p on p.id = c.user_id
    where c.gift_id = p_gift
    order by c.won desc, c.created_at asc
    limit 200;
end; $$;
grant execute on function public.bot_gift_winners(uuid) to authenticated;

-- ---------- 9) SORU SOR ----------
create table if not exists public.bot_questions (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text,
  ends_at timestamptz not null,
  target_tags text[] not null default '{}',
  closed boolean not null default false,
  created_by uuid,
  created_at timestamptz not null default now()
);
alter table public.bot_questions enable row level security;

create table if not exists public.bot_question_targets (
  question_id uuid not null references public.bot_questions (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  primary key (question_id, user_id)
);
alter table public.bot_question_targets enable row level security;

create table if not exists public.bot_question_answers (
  question_id uuid not null references public.bot_questions (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  answer text not null,
  created_at timestamptz not null default now(),
  primary key (question_id, user_id)
);
alter table public.bot_question_answers enable row level security;

-- 9.1) Soru oluştur + gönder
create or replace function public.bot_question_create(
  p_title text,
  p_body text,
  p_minutes integer,
  p_tags text[]
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_ends timestamptz;
  v_target uuid;
  v_title text := left(trim(coalesce(p_title, '')), 120);
  v_minutes integer := greatest(5, least(coalesce(p_minutes, 1440), 20160));
  v_tags text[] := coalesce(p_tags, '{}'::text[]);
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  if v_title = '' then raise exception 'Soru başlığı boş olamaz'; end if;

  v_ends := now() + make_interval(mins => v_minutes);

  insert into public.bot_questions (title, body, ends_at, target_tags, created_by)
  values (
    v_title,
    nullif(trim(coalesce(p_body, '')), ''),
    v_ends,
    v_tags,
    auth.uid()
  )
  returning id into v_id;

  for v_target in
    select public.bot_targets(case when cardinality(v_tags) = 0 then null else v_tags end)
  loop
    insert into public.bot_question_targets (question_id, user_id) values (v_id, v_target)
    on conflict do nothing;

    perform public.bot_send_to(
      v_target,
      'Soru: ' || v_title,
      'question',
      jsonb_build_object(
        'question_id', v_id,
        'title', v_title,
        'body', coalesce(p_body, ''),
        'ends_at', v_ends
      )
    );
  end loop;

  return v_id;
end; $$;
grant execute on function public.bot_question_create(text, text, integer, text[]) to authenticated;

-- 9.2) Soru durumu (kendi cevabın + toplam cevap)
create or replace function public.bot_question_state(p_question uuid)
returns jsonb language plpgsql security definer stable set search_path = public as $$
declare
  v_row public.bot_questions;
  v_my text;
  v_total integer;
begin
  select * into v_row from public.bot_questions where id = p_question;
  if not found then return null; end if;

  if not (public.is_owner()
    or exists (
      select 1 from public.bot_question_targets t
       where t.question_id = p_question and t.user_id = auth.uid()
    )) then
    raise exception 'Yetkisiz';
  end if;

  select a.answer into v_my
    from public.bot_question_answers a
   where a.question_id = p_question and a.user_id = auth.uid();

  select count(*)::int into v_total
    from public.bot_question_answers a
   where a.question_id = p_question;

  return jsonb_build_object(
    'id', v_row.id,
    'title', v_row.title,
    'body', coalesce(v_row.body, ''),
    'ends_at', v_row.ends_at,
    'open', v_row.ends_at > now(),
    'my_answer', v_my,
    'total', v_total
  );
end; $$;
grant execute on function public.bot_question_state(uuid) to authenticated;

-- 9.3) Cevap gönder / güncelle
create or replace function public.bot_question_answer(p_question uuid, p_answer text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_row public.bot_questions;
  v_uid uuid := auth.uid();
  v_text text := trim(coalesce(p_answer, ''));
begin
  if v_uid is null then raise exception 'Giriş yapmalısın'; end if;

  select * into v_row from public.bot_questions where id = p_question;
  if not found then raise exception 'Soru bulunamadı'; end if;
  if v_row.ends_at <= now() then raise exception 'Sorunun süresi doldu'; end if;
  if v_text = '' then raise exception 'Cevap boş olamaz'; end if;
  if char_length(v_text) > 1000 then raise exception 'Cevap en fazla 1000 karakter olabilir'; end if;
  if not exists (
    select 1 from public.bot_question_targets t
     where t.question_id = p_question and t.user_id = v_uid
  ) then
    raise exception 'Bu soru sana gönderilmedi';
  end if;

  insert into public.bot_question_answers (question_id, user_id, answer, created_at)
  values (p_question, v_uid, v_text, now())
  on conflict (question_id, user_id)
  do update set answer = excluded.answer, created_at = now();

  return jsonb_build_object('ok', true, 'my_answer', v_text);
end; $$;
grant execute on function public.bot_question_answer(uuid, text) to authenticated;

-- 9.4) Süre bitince "süre doldu" mesajı
create or replace function public.bot_question_finalize(p_question uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_row public.bot_questions;
  v_target uuid;
  v_total integer;
  v_sent integer := 0;
begin
  if not (public.is_owner()
    or coalesce(current_setting('app.bot_worker', true), 'off') = 'on') then
    raise exception 'Bu işlem yalnızca kurucuya açık';
  end if;

  select * into v_row from public.bot_questions where id = p_question;
  if not found then return 0; end if;
  if v_row.closed then return 0; end if;
  if v_row.ends_at > now() then return 0; end if;

  select count(*)::int into v_total
    from public.bot_question_answers a
   where a.question_id = p_question;

  for v_target in
    select t.user_id from public.bot_question_targets t where t.question_id = p_question
  loop
    perform public.bot_send_to(
      v_target,
      'Soru süresi doldu: ' || v_row.title,
      'question_end',
      jsonb_build_object(
        'question_id', v_row.id,
        'title', v_row.title,
        'ends_at', v_row.ends_at,
        'total', v_total
      )
    );
    v_sent := v_sent + 1;
  end loop;

  update public.bot_questions set closed = true where id = p_question;
  return v_sent;
end; $$;
grant execute on function public.bot_question_finalize(uuid) to authenticated;

create or replace function public.bot_question_sync()
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_row record;
  v_total integer := 0;
begin
  perform set_config('app.bot_worker', 'on', true);
  for v_row in
    select q.id from public.bot_questions q
     where q.closed = false and q.ends_at <= now()
     order by q.ends_at
     limit 25
  loop
    v_total := v_total + public.bot_question_finalize(v_row.id);
  end loop;
  perform set_config('app.bot_worker', 'off', true);
  return v_total;
end; $$;
grant execute on function public.bot_question_sync() to authenticated;

-- 9.5) Panel listesi / cevaplar / silme
create or replace function public.bot_questions_list()
returns table(
  id uuid,
  title text,
  ends_at timestamptz,
  closed boolean,
  targets integer,
  answers integer,
  created_at timestamptz
) language plpgsql security definer stable set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  return query
    select q.id,
           q.title,
           q.ends_at,
           q.closed,
           (select count(*)::int from public.bot_question_targets t where t.question_id = q.id),
           (select count(*)::int from public.bot_question_answers a where a.question_id = q.id),
           q.created_at
      from public.bot_questions q
     order by q.created_at desc
     limit 100;
end; $$;
grant execute on function public.bot_questions_list() to authenticated;

create or replace function public.bot_question_report(p_question uuid)
returns jsonb language plpgsql security definer stable set search_path = public as $$
declare
  v_row public.bot_questions;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select * into v_row from public.bot_questions where id = p_question;
  if not found then return null; end if;

  return jsonb_build_object(
    'id', v_row.id,
    'title', v_row.title,
    'body', coalesce(v_row.body, ''),
    'ends_at', v_row.ends_at,
    'closed', v_row.closed,
    'targets', (select count(*)::int from public.bot_question_targets t where t.question_id = v_row.id),
    'total', (select count(*)::int from public.bot_question_answers a where a.question_id = v_row.id),
    'answers', coalesce((
      select jsonb_agg(jsonb_build_object(
        'username', p.username,
        'answer', a.answer,
        'at', a.created_at
      ) order by a.created_at)
        from public.bot_question_answers a
        join public.profiles p on p.id = a.user_id
       where a.question_id = v_row.id
    ), '[]'::jsonb)
  );
end; $$;
grant execute on function public.bot_question_report(uuid) to authenticated;

create or replace function public.bot_question_delete(p_question uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  delete from public.messages
   where sender_id = public.bot_id()
     and kind in ('question', 'question_end')
     and meta ->> 'question_id' = p_question::text;

  delete from public.bot_questions where id = p_question;
end; $$;
grant execute on function public.bot_question_delete(uuid) to authenticated;


notify pgrst, 'reload schema';
