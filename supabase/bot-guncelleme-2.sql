-- =====================================================================
--  LUMI BOT — GÜNCELLEME 2
--  - Zengin metin (HTML) desteği
--  - DM mesajlarını "kampanya" olarak gruplama ve herkesten silme
--  Supabase > SQL Editor'e yapıştırıp bir kez çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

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
  v_plain text;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  if coalesce(trim(p_title), '') = '' then raise exception 'Başlık boş olamaz'; end if;

  v_plain := public.bot_strip_html(p_body);

  insert into public.bot_gifts (title, body, reward, winners, remaining, created_by)
  values (p_title, coalesce(v_plain, ''), coalesce(p_reward, '{}'::jsonb), v_winners, v_winners, auth.uid())
  returning id into v_id;

  v_meta := jsonb_build_object(
    'gift_id', v_id,
    'title', p_title,
    'body', coalesce(v_plain, ''),
    'html', coalesce(p_body, ''),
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
grant execute on function public.bot_gift_create(text, text, integer, jsonb) to authenticated;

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

notify pgrst, 'reload schema';
