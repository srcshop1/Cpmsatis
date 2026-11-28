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
