-- =============================================================
--  YAPAY ZEKÂ DEVRİ — v3
--    1) İlan fotoğrafı: create_listing / update_listing artık "images" alır
--    2) Otomatik cevap: biri ilana mesaj yazınca ANINDA cevap (tetikleyici)
--       - tek bir ilan ya da tüm ilanlar seçilebilir
--    3) İzin kontrolü sıkı: bilinmeyen izin sessizce düşmez, hata verir
--  v1 + v2 çalıştırıldıktan sonra çalıştır. Tekrar çalıştırılabilir.
-- =============================================================

-- ---------- 1) OTOMATİK CEVAP: İLAN KAPSAMI ----------
alter table public.ai_auto_reply add column if not exists listing_id uuid references public.listings (id) on delete cascade;
alter table public.ai_auto_reply add column if not exists trigger_on_message boolean not null default true;

drop function if exists public.ai_autoreply_set(boolean, text, integer);
drop function if exists public.ai_autoreply_set(boolean, text, integer, uuid, boolean);

create or replace function public.ai_autoreply_set(
  p_enabled boolean,
  p_template text,
  p_cooldown integer default 60,
  p_listing uuid default null,
  p_trigger boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_template text := coalesce(btrim(p_template), '');
  v_cooldown integer := coalesce(p_cooldown, 60);
begin
  if v_user is null then
    raise exception 'Bu işlem için giriş yapmalısın';
  end if;
  if p_enabled and char_length(v_template) < 5 then
    raise exception 'Otomatik cevap metni en az 5 karakter olmalı';
  end if;
  if char_length(v_template) > 1000 then
    raise exception 'Otomatik cevap metni en fazla 1000 karakter olabilir';
  end if;
  if v_cooldown < 1 or v_cooldown > 10080 then
    raise exception 'Bekleme süresi 1 dakika ile 7 gün arasında olmalı';
  end if;
  if p_listing is not null then
    if not exists (select 1 from public.listings where id = p_listing and seller_id = v_user) then
      raise exception 'Seçilen ilan bulunamadı ya da sana ait değil';
    end if;
  end if;

  insert into public.ai_auto_reply (user_id, enabled, template, cooldown_minutes, listing_id, trigger_on_message, updated_at)
  values (v_user, coalesce(p_enabled, false), v_template, v_cooldown, p_listing, coalesce(p_trigger, true), now())
  on conflict (user_id) do update
    set enabled = excluded.enabled,
        template = excluded.template,
        cooldown_minutes = excluded.cooldown_minutes,
        listing_id = excluded.listing_id,
        trigger_on_message = excluded.trigger_on_message,
        updated_at = now();

  return jsonb_build_object('ok', true, 'enabled', coalesce(p_enabled, false));
end;
$$;

grant execute on function public.ai_autoreply_set(boolean, text, integer, uuid, boolean) to authenticated;

create or replace function public.ai_autoreply_get()
returns jsonb
language sql
security definer
stable
set search_path = public
as $$
  select coalesce(
    (
      select jsonb_build_object(
        'ok', true,
        'enabled', a.enabled,
        'template', a.template,
        'cooldown_minutes', a.cooldown_minutes,
        'listing_id', a.listing_id,
        'listing_title', (select l.title from public.listings l where l.id = a.listing_id),
        'trigger_on_message', a.trigger_on_message,
        'updated_at', a.updated_at
      )
      from public.ai_auto_reply a
      where a.user_id = auth.uid()
    ),
    jsonb_build_object(
      'ok', true, 'enabled', false, 'template', '', 'cooldown_minutes', 60,
      'listing_id', null, 'listing_title', null, 'trigger_on_message', true
    )
  );
$$;

grant execute on function public.ai_autoreply_get() to authenticated;

-- ---------- 2) ANINDA OTOMATİK CEVAP (TETİKLEYİCİ) ----------
create or replace function public.ai_auto_reply_on_message()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_recipient uuid;
  v_listing uuid;
  v_is_bot boolean;
  v_setting public.ai_auto_reply;
  v_name text;
  v_body text;
begin
  -- Kendi yazdığımız otomatik cevap tekrar tetiklemesin
  if coalesce(current_setting('cpm.ai_auto', true), '') = '1' then
    return new;
  end if;
  if new.sender_id is null then
    return new;
  end if;

  select case when c.user_a = new.sender_id then c.user_b else c.user_a end, c.listing_id
    into v_recipient, v_listing
  from public.conversations c
  where c.id = new.conversation_id;

  if v_recipient is null then
    return new;
  end if;

  -- Bot hesabına otomatik cevap yazmayalım
  select coalesce(is_bot, false) into v_is_bot from public.profiles where id = new.sender_id;
  if v_is_bot then
    return new;
  end if;

  select * into v_setting from public.ai_auto_reply where user_id = v_recipient;
  if not found or v_setting.enabled is not true or v_setting.trigger_on_message is not true then
    return new;
  end if;

  -- İlan kapsamı: belirli ilan seçilmişse yalnız o ilanın sohbeti
  if v_setting.listing_id is not null then
    if v_listing is null or v_listing <> v_setting.listing_id then
      return new;
    end if;
  elsif v_listing is null then
    -- kapsam "tüm ilanlar" ise ilansız sohbetlere dokunmayalım
    return new;
  end if;

  -- Bekleme süresi (aynı sohbete)
  if exists (
    select 1 from public.ai_audit a
    where a.user_id = v_recipient
      and a.action = 'auto_reply'
      and a.payload ->> 'conversation_id' = new.conversation_id::text
      and a.created_at > now() - (v_setting.cooldown_minutes || ' minutes')::interval
  ) then
    return new;
  end if;

  select username into v_name from public.profiles where id = new.sender_id;
  v_body := replace(v_setting.template, '{isim}', coalesce(v_name, ''));
  v_body := replace(v_body, '{ad}', coalesce(v_name, ''));
  v_body := replace(v_body, '{ilan}', coalesce((select title from public.listings where id = v_listing), ''));
  if char_length(btrim(v_body)) < 1 then
    return new;
  end if;

  perform set_config('cpm.ai_auto', '1', true);

  insert into public.messages (conversation_id, sender_id, body)
  values (new.conversation_id, v_recipient, left(v_body, 2000));

  update public.conversations set last_message_at = now() where id = new.conversation_id;

  insert into public.ai_audit (agent_id, user_id, action, payload, new_value, result)
  values (
    null, v_recipient, 'auto_reply',
    jsonb_build_object('conversation_id', new.conversation_id, 'auto', true, 'listing_id', v_listing),
    jsonb_build_object('body', left(v_body, 300)),
    'Yeni mesaja otomatik cevap'
  );

  return new;
end;
$$;

drop trigger if exists messages_ai_auto_reply on public.messages;
create trigger messages_ai_auto_reply
after insert on public.messages
for each row execute function public.ai_auto_reply_on_message();

-- ---------- 3) İZİN KONTROLÜ SIKI ----------
create or replace function public.ai_agent_create(
  p_label text default 'Yapay zekâ',
  p_scopes text[] default array['read_listings']::text[],
  p_days integer default 30,
  p_daily_limit integer default 20,
  p_price_floor numeric default null,
  p_price_ceiling numeric default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_token text;
  v_scopes text[];
  v_bad text;
  v_days integer := coalesce(p_days, 30);
  v_limit integer := coalesce(p_daily_limit, 20);
  v_count integer;
  v_expires timestamptz;
  v_id uuid;
begin
  if v_user is null then
    raise exception 'Bu işlem için giriş yapmalısın';
  end if;

  select count(*) into v_count
  from public.ai_agents
  where user_id = v_user and revoked_at is null;

  if v_count >= 3 then
    raise exception 'En fazla 3 aktif anahtar tutabilirsin. Önce birini iptal et.';
  end if;

  -- Bilinmeyen izin varsa sessizce düşürmek yerine hata ver
  select string_agg(distinct s, ', ') into v_bad
  from unnest(coalesce(p_scopes, '{}'::text[])) as s
  where not (s = any (public.ai_scope_list()));

  if v_bad is not null then
    raise exception 'Tanınmayan izin: %. Bu izinler için SQL güncellemesi çalıştırılmalı.', v_bad;
  end if;

  select coalesce(array_agg(distinct s order by s), '{}'::text[]) into v_scopes
  from unnest(coalesce(p_scopes, '{}'::text[])) as s
  where s = any (public.ai_scope_list());

  if coalesce(array_length(v_scopes, 1), 0) = 0 then
    raise exception 'En az bir izin seçmelisin';
  end if;

  if v_limit < 1 or v_limit > 500 then
    raise exception 'Günlük işlem limiti 1 ile 500 arasında olmalı';
  end if;
  if v_days < 0 or v_days > 365 then
    raise exception 'Süre 0 (süresiz) ile 365 gün arasında olmalı';
  end if;
  if p_price_floor is not null and (p_price_floor < 0 or p_price_floor > 50000000) then
    raise exception 'Taban fiyat 0 ile 50.000.000 arasında olmalı';
  end if;
  if p_price_ceiling is not null and (p_price_ceiling < 0 or p_price_ceiling > 50000000) then
    raise exception 'Tavan fiyat 0 ile 50.000.000 arasında olmalı';
  end if;
  if p_price_floor is not null and p_price_ceiling is not null and p_price_floor > p_price_ceiling then
    raise exception 'Taban fiyat tavan fiyattan büyük olamaz';
  end if;

  v_expires := case when v_days = 0 then null else now() + (v_days || ' days')::interval end;
  v_token := 'cpm_ai_' || encode(extensions.gen_random_bytes(18), 'hex');

  insert into public.ai_agents (
    user_id, label, token_hash, token_hint, scopes, daily_limit, price_floor, price_ceiling, expires_at
  ) values (
    v_user,
    coalesce(nullif(btrim(p_label), ''), 'Yapay zekâ'),
    public.ai_token_hash(v_token),
    'cpm_ai_' || substr(v_token, 8, 6) || '…',
    v_scopes,
    v_limit,
    p_price_floor,
    p_price_ceiling,
    v_expires
  )
  returning id into v_id;

  insert into public.ai_audit (agent_id, user_id, action, payload, result)
  values (
    v_id, v_user, 'create',
    jsonb_build_object('scopes', v_scopes, 'days', v_days, 'daily_limit', v_limit),
    'Anahtar oluşturuldu'
  );

  return jsonb_build_object(
    'ok', true,
    'id', v_id,
    'token', v_token,
    'scopes', v_scopes,
    'daily_limit', v_limit,
    'expires_at', v_expires
  );
end;
$$;

grant execute on function public.ai_agent_create(text, text[], integer, integer, numeric, numeric) to authenticated;

-- ---------- 4) FOTOĞRAF EKLEME (ayrı komut, ai_action'a bağlanır) ----------
-- v2'deki ai_action'ı bozmadan fotoğraf desteği eklemek için ince bir sarmalayıcı:
-- eski fonksiyon "ai_action_core" olarak saklanır, yeni ai_action set_listing_images'i yakalar.
do $$
begin
  if not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ai_action_core'
  ) and exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'ai_action'
  ) then
    alter function public.ai_action(text, text, jsonb) rename to ai_action_core;
  end if;
end
$$;

revoke execute on function public.ai_action_core(text, text, jsonb) from anon, authenticated;

create or replace function public.ai_action(
  p_token text,
  p_action text,
  p_payload jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_agent public.ai_agents;
  v_action text := lower(btrim(coalesce(p_action, '')));
  v_payload jsonb := coalesce(p_payload, '{}'::jsonb);
  v_listing public.listings;
  v_images text[];
  v_title text;
begin
  -- Yalnızca yeni komutu ele al, gerisini eski kapıya devret
  if v_action <> 'set_listing_images' then
    return public.ai_action_core(p_token, p_action, p_payload);
  end if;

  if coalesce(btrim(p_token), '') = '' then
    raise exception 'Anahtar gerekli';
  end if;

  select * into v_agent from public.ai_agents
  where token_hash = public.ai_token_hash(btrim(p_token))
  limit 1;

  if not found then
    raise exception 'Anahtar geçersiz';
  end if;
  if v_agent.revoked_at is not null then
    raise exception 'Bu anahtar iptal edilmiş';
  end if;
  if v_agent.expires_at is not null and v_agent.expires_at < now() then
    raise exception 'Anahtarın süresi dolmuş';
  end if;
  if not ('edit_listing' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın ilan düzenleme izni yok';
  end if;
  if (v_payload ->> 'listing_id') is null then
    raise exception 'listing_id gerekli';
  end if;

  select * into v_listing from public.listings
  where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_agent.user_id;

  if not found then
    raise exception 'İlan bulunamadı ya da sana ait değil';
  end if;

  if jsonb_typeof(v_payload -> 'images') = 'array' then
    select coalesce(array_agg(x), '{}'::text[]) into v_images
    from jsonb_array_elements_text(v_payload -> 'images') as x
    where x ~* '^https?://' and char_length(x) <= 600;
  else
    v_images := '{}'::text[];
  end if;

  if coalesce(array_length(v_images, 1), 0) > 6 then
    raise exception 'En fazla 6 fotoğraf eklenebilir';
  end if;

  update public.listings
  set images = v_images, updated_at = now()
  where id = v_listing.id;

  insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
  values (
    v_agent.id, v_agent.user_id, 'set_listing_images',
    jsonb_build_object('listing_id', v_listing.id, 'title', v_listing.title),
    jsonb_build_object('images', v_listing.images),
    jsonb_build_object('images', v_images),
    'Fotoğraflar güncellendi'
  );

  update public.ai_agents set last_used_at = now() where id = v_agent.id;

  v_title := v_listing.title;
  return jsonb_build_object('ok', true, 'listing_id', v_listing.id, 'title', v_title, 'images', v_images);
end;
$$;

grant execute on function public.ai_action(text, text, jsonb) to anon, authenticated;

-- ---------- 5) GERİ AL: fotoğraflar da geri gelir ----------
create or replace function public.ai_audit_undo(p_audit uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_row public.ai_audit;
  v_listing public.listings;
  v_price numeric;
  v_restore text;
  v_images text[];
begin
  if v_user is null then
    raise exception 'Bu işlem için giriş yapmalısın';
  end if;

  select * into v_row from public.ai_audit where id = p_audit and user_id = v_user;
  if not found then
    raise exception 'Kayıt bulunamadı';
  end if;
  if v_row.undone then
    raise exception 'Bu işlem zaten geri alınmış';
  end if;

  if v_row.action = 'update_price' then
    v_price := (v_row.old_value ->> 'price')::numeric;
    select * into v_listing from public.listings
    where id = (v_row.payload ->> 'listing_id')::uuid and seller_id = v_user;
    if not found then
      raise exception 'İlan bulunamadı';
    end if;
    update public.listings set price = v_price, updated_at = now() where id = v_listing.id;

  elsif v_row.action = 'renew_listing' then
    update public.listings
    set created_at = (v_row.old_value ->> 'created_at')::timestamptz, updated_at = now()
    where id = (v_row.payload ->> 'listing_id')::uuid and seller_id = v_user;

  elsif v_row.action = 'update_listing' then
    select * into v_listing from public.listings
    where id = (v_row.payload ->> 'listing_id')::uuid and seller_id = v_user;
    if not found then
      raise exception 'İlan bulunamadı';
    end if;

    select coalesce(array_agg(x), null) into v_images
    from jsonb_array_elements_text(coalesce(v_row.old_value -> 'images', 'null'::jsonb)) as x;

    update public.listings
    set title = coalesce(v_row.old_value ->> 'title', title),
        price = coalesce((v_row.old_value ->> 'price')::numeric, price),
        description_html = coalesce(v_row.old_value ->> 'description_html', description_html),
        category = coalesce(v_row.old_value ->> 'category', category),
        images = coalesce(v_images, images),
        updated_at = now()
    where id = v_listing.id;

    if exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = 'listings' and column_name = 'categories'
    ) then
      execute 'update public.listings set categories = $1 where id = $2'
        using array[v_listing.category], v_listing.id;
    end if;

  elsif v_row.action = 'delete_listing' then
    v_restore := coalesce(v_row.old_value ->> 'status', 'active');
    update public.listings
    set status = v_restore, updated_at = now()
    where id = (v_row.payload ->> 'listing_id')::uuid and seller_id = v_user;

  elsif v_row.action = 'set_listing_images' then
    select coalesce(array_agg(x), '{}'::text[]) into v_images
    from jsonb_array_elements_text(coalesce(v_row.old_value -> 'images', '[]'::jsonb)) as x;
    update public.listings
    set images = v_images, updated_at = now()
    where id = (v_row.payload ->> 'listing_id')::uuid and seller_id = v_user;

  elsif v_row.action = 'create_listing' then
    update public.listings
    set status = 'removed', updated_at = now()
    where id = (v_row.payload ->> 'listing_id')::uuid and seller_id = v_user;

  else
    raise exception 'Bu işlem geri alınamaz';
  end if;

  update public.ai_audit set undone = true, undone_at = now() where id = p_audit;

  return jsonb_build_object('ok', true);
end;
$$;

grant execute on function public.ai_audit_undo(uuid) to authenticated;

-- ---------- 6) GÜNLÜK: fotoğraf işlemi de geri alınabilir ----------
create or replace function public.ai_audit_list(p_limit integer default 30)
returns jsonb
language sql
security definer
stable
set search_path = public
as $$
  select jsonb_build_object(
    'ok', true,
    'rows', coalesce(
      jsonb_agg(
        jsonb_build_object(
          'id', l.id,
          'agent', a.label,
          'hint', a.token_hint,
          'action', l.action,
          'payload', l.payload,
          'old_value', l.old_value,
          'new_value', l.new_value,
          'result', l.result,
          'undone', l.undone,
          'created_at', l.created_at,
          'undoable',
            l.action in (
              'update_price', 'renew_listing',
              'create_listing', 'update_listing', 'delete_listing', 'set_listing_images'
            )
            and not l.undone
        )
        order by l.created_at desc
      ),
      '[]'::jsonb
    )
  )
  from (
    select * from public.ai_audit
    where user_id = auth.uid()
    order by created_at desc
    limit greatest(1, least(coalesce(p_limit, 30), 200))
  ) l
  left join public.ai_agents a on a.id = l.agent_id;
$$;

grant execute on function public.ai_audit_list(integer) to authenticated;
