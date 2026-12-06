-- =============================================================
--  YAPAY ZEKÂ DEVRİ — v2 (ilan oluştur / düzenle / sil + otomatik cevap)
--  v1 (supabase/yapay-zeka-devri.sql) üzerine eklenir.
--  Tekrar çalıştırılabilir: hata vermez.
-- =============================================================

-- ---------- 1) OTOMATİK CEVAP AYARI ----------
create table if not exists public.ai_auto_reply (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  enabled boolean not null default false,
  template text not null default 'Merhaba {isim}, mesajın için teşekkürler. İlan hâlâ yayında; detaylar için buradayım.',
  cooldown_minutes integer not null default 60,
  updated_at timestamptz not null default now()
);

alter table public.ai_auto_reply enable row level security;

drop policy if exists "AI otomatik cevap kendi" on public.ai_auto_reply;
create policy "AI otomatik cevap kendi" on public.ai_auto_reply for select to authenticated
  using (user_id = auth.uid());

revoke insert, update, delete on public.ai_auto_reply from anon, authenticated;

-- ---------- 2) İZİN LİSTESİ (yeni izinlerle) ----------
create or replace function public.ai_scope_list()
returns text[]
language sql
immutable
as $$
  select array[
    'read_listings', 'update_price', 'renew_listing',
    'read_messages', 'reply_message', 'read_orders',
    'create_listing', 'edit_listing', 'delete_listing', 'auto_reply'
  ]::text[];
$$;

-- ---------- 3) OTOMATİK CEVAP AYARLARI (panel) ----------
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
        'updated_at', a.updated_at
      )
      from public.ai_auto_reply a
      where a.user_id = auth.uid()
    ),
    jsonb_build_object('ok', true, 'enabled', false, 'template', '', 'cooldown_minutes', 60)
  );
$$;

grant execute on function public.ai_autoreply_get() to authenticated;

create or replace function public.ai_autoreply_set(
  p_enabled boolean,
  p_template text,
  p_cooldown integer default 60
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
  if v_cooldown < 5 or v_cooldown > 10080 then
    raise exception 'Bekleme süresi 5 dakika ile 7 gün arasında olmalı';
  end if;

  insert into public.ai_auto_reply (user_id, enabled, template, cooldown_minutes, updated_at)
  values (v_user, coalesce(p_enabled, false), v_template, v_cooldown, now())
  on conflict (user_id) do update
    set enabled = excluded.enabled,
        template = excluded.template,
        cooldown_minutes = excluded.cooldown_minutes,
        updated_at = now();

  return jsonb_build_object('ok', true, 'enabled', coalesce(p_enabled, false));
end;
$$;

grant execute on function public.ai_autoreply_set(boolean, text, integer) to authenticated;

-- ---------- 4) KAPI v2 ----------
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
  v_user uuid;
  v_listing public.listings;
  v_conv public.conversations;
  v_price numeric;
  v_body text;
  v_conv_id uuid;
  v_result jsonb;
  v_count integer;
  v_is_write boolean;
  v_has_categories boolean;
  v_title text;
  v_category text;
  v_categories text[];
  v_description text;
  v_template text;
  v_cooldown integer;
  v_new_id uuid;
  v_row record;
begin
  if v_action = '' then
    raise exception 'İşlem adı boş olamaz';
  end if;
  if coalesce(btrim(p_token), '') = '' then
    raise exception 'Anahtar gerekli';
  end if;

  select * into v_agent
  from public.ai_agents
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

  -- Sayaç yalnızca yazma işlemlerini kapsar.
  v_is_write := v_action in (
    'update_price', 'renew_listing', 'reply_message',
    'create_listing', 'update_listing', 'delete_listing',
    'auto_reply_run', 'auto_reply_all'
  );

  if v_agent.calls_date <> current_date then
    update public.ai_agents
    set calls_date = current_date, calls_today = 0
    where id = v_agent.id;
    v_agent.calls_date := current_date;
    v_agent.calls_today := 0;
  end if;

  if v_is_write and v_agent.calls_today >= v_agent.daily_limit then
    raise exception 'Günlük yazma limiti doldu (%). Yarın tekrar dene.', v_agent.daily_limit;
  end if;

  if v_is_write then
    update public.ai_agents
    set calls_today = calls_today + 1, last_used_at = now()
    where id = v_agent.id;
  else
    update public.ai_agents set last_used_at = now() where id = v_agent.id;
  end if;

  v_user := v_agent.user_id;
  v_has_categories := exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'listings' and column_name = 'categories'
  );

  -- ---- whoami ----
  if v_action = 'whoami' then
    return jsonb_build_object(
      'ok', true,
      'username', (select username from public.profiles where id = v_user),
      'scopes', v_agent.scopes,
      'daily_limit', v_agent.daily_limit,
      'writes_today', v_agent.calls_today + case when v_is_write then 1 else 0 end,
      'price_floor', v_agent.price_floor,
      'price_ceiling', v_agent.price_ceiling,
      'expires_at', v_agent.expires_at,
      'auto_reply', coalesce((select enabled from public.ai_auto_reply where user_id = v_user), false),
      'commands', jsonb_build_array(
        'whoami', 'list_my_listings', 'list_messages', 'list_orders',
        'update_price', 'renew_listing', 'reply_message',
        'create_listing', 'update_listing', 'delete_listing',
        'list_needs_reply', 'auto_reply_run', 'auto_reply_all'
      )
    );
  end if;

  -- ---- izin kontrolü ----
  if v_action = 'list_my_listings' and not ('read_listings' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın ilan okuma izni yok';
  end if;
  if v_action = 'create_listing' and not ('create_listing' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın ilan oluşturma izni yok';
  end if;
  if v_action = 'update_price' and not ('update_price' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın fiyat güncelleme izni yok';
  end if;
  if v_action = 'renew_listing' and not ('renew_listing' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın ilan yenileme izni yok';
  end if;
  if v_action = 'update_listing' and not ('edit_listing' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın ilan düzenleme izni yok';
  end if;
  if v_action = 'delete_listing' and not ('delete_listing' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın ilan silme izni yok';
  end if;
  if v_action = 'list_messages' and not ('read_messages' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın mesaj okuma izni yok';
  end if;
  if v_action = 'reply_message' and not ('reply_message' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın mesaja cevap yazma izni yok';
  end if;
  if v_action in ('list_needs_reply', 'auto_reply_run', 'auto_reply_all')
    and not ('auto_reply' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın otomatik cevap izni yok';
  end if;
  if v_action = 'list_orders' and not ('read_orders' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın sipariş okuma izni yok';
  end if;

  -- ---- list_my_listings ----
  if v_action = 'list_my_listings' then
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'listing_id', l.id,
          'title', l.title,
          'price', l.price,
          'status', l.status,
          'category', l.category,
          'created_at', l.created_at,
          'expires_at', l.created_at + interval '15 days'
        )
        order by l.created_at desc
      ),
      '[]'::jsonb
    )
    into v_result
    from (
      select * from public.listings
      where seller_id = v_user
      order by created_at desc
      limit 50
    ) l;

    return jsonb_build_object('ok', true, 'count', jsonb_array_length(v_result), 'listings', v_result);
  end if;

  -- ---- create_listing ----
  if v_action = 'create_listing' then
    v_title := btrim(coalesce(v_payload ->> 'title', ''));
    if char_length(v_title) < 5 or char_length(v_title) > 72 then
      raise exception 'Başlık 5 ile 72 karakter arasında olmalı';
    end if;
    if (v_payload ->> 'price') is null then
      raise exception 'price gerekli';
    end if;
    begin
      v_price := (v_payload ->> 'price')::numeric;
    exception when others then
      raise exception 'price sayı olmalı';
    end;
    if v_price < 0 or v_price > 50000000 then
      raise exception 'Fiyat 0 ile 50.000.000 arasında olmalı';
    end if;
    if v_agent.price_floor is not null and v_price < v_agent.price_floor then
      raise exception 'Fiyat taban sınırın altında (en az %)', v_agent.price_floor;
    end if;
    if v_agent.price_ceiling is not null and v_price > v_agent.price_ceiling then
      raise exception 'Fiyat tavan sınırın üstünde (en fazla %)', v_agent.price_ceiling;
    end if;

    v_category := lower(coalesce(v_payload ->> 'category', 'satilik'));
    if v_category not in ('cpm1', 'cpm2', 'takas', 'satilik', 'cizim', 'krom') then
      raise exception 'Kategori şunlardan biri olmalı: cpm1, cpm2, takas, satilik, cizim, krom';
    end if;

    v_description := coalesce(v_payload ->> 'description', '');

    if jsonb_typeof(v_payload -> 'categories') = 'array' then
      select coalesce(array_agg(distinct c), '{}'::text[]) into v_categories
      from jsonb_array_elements_text(v_payload -> 'categories') as c
      where lower(c) in ('cpm1', 'cpm2', 'takas', 'satilik', 'cizim', 'krom');
    else
      v_categories := array[v_category];
    end if;
    if coalesce(array_length(v_categories, 1), 0) = 0 then
      v_categories := array[v_category];
    end if;

    if v_has_categories then
      execute 'insert into public.listings (seller_id, title, description_html, price, category, categories, status)
               values ($1, $2, $3, $4, $5, $6, ''active'') returning id'
        into v_new_id
        using v_user, v_title, v_description, v_price, v_category, v_categories;
    else
      insert into public.listings (seller_id, title, description_html, price, category, status)
      values (v_user, v_title, v_description, v_price, v_category, 'active')
      returning id into v_new_id;
    end if;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (
      v_agent.id, v_user, 'create_listing',
      jsonb_build_object('listing_id', v_new_id, 'title', v_title),
      null,
      jsonb_build_object('title', v_title, 'price', v_price, 'category', v_category),
      'İlan oluşturuldu'
    );

    return jsonb_build_object('ok', true, 'listing_id', v_new_id, 'title', v_title, 'price', v_price);
  end if;

  -- ---- update_listing ----
  if v_action = 'update_listing' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli (önce list_my_listings çağır)';
    end if;

    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;

    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;
    if v_listing.status = 'removed' then
      raise exception 'Bu ilan silinmiş, düzenlenemez';
    end if;

    v_title := v_listing.title;
    v_price := v_listing.price;
    v_description := coalesce(v_listing.description_html, '');
    v_categories := array[v_listing.category];

    if (v_payload ->> 'title') is not null then
      v_title := btrim(v_payload ->> 'title');
      if char_length(v_title) < 5 or char_length(v_title) > 72 then
        raise exception 'Başlık 5 ile 72 karakter arasında olmalı';
      end if;
    end if;

    if (v_payload ->> 'price') is not null then
      begin
        v_price := (v_payload ->> 'price')::numeric;
      exception when others then
        raise exception 'price sayı olmalı';
      end;
      if v_price < 0 or v_price > 50000000 then
        raise exception 'Fiyat 0 ile 50.000.000 arasında olmalı';
      end if;
      if v_agent.price_floor is not null and v_price < v_agent.price_floor then
        raise exception 'Fiyat taban sınırın altında (en az %)', v_agent.price_floor;
      end if;
      if v_agent.price_ceiling is not null and v_price > v_agent.price_ceiling then
        raise exception 'Fiyat tavan sınırın üstünde (en fazla %)', v_agent.price_ceiling;
      end if;
    end if;

    if (v_payload ->> 'description') is not null then
      v_description := v_payload ->> 'description';
    end if;

    if (v_payload ->> 'category') is not null then
      v_category := lower(v_payload ->> 'category');
      if v_category not in ('cpm1', 'cpm2', 'takas', 'satilik', 'cizim', 'krom') then
        raise exception 'Kategori şunlardan biri olmalı: cpm1, cpm2, takas, satilik, cizim, krom';
      end if;
    else
      v_category := v_listing.category;
    end if;

    if jsonb_typeof(v_payload -> 'categories') = 'array' then
      select coalesce(array_agg(distinct c), '{}'::text[]) into v_categories
      from jsonb_array_elements_text(v_payload -> 'categories') as c
      where lower(c) in ('cpm1', 'cpm2', 'takas', 'satilik', 'cizim', 'krom');
      if coalesce(array_length(v_categories, 1), 0) = 0 then
        v_categories := array[v_category];
      end if;
    end if;

    if v_has_categories then
      execute 'update public.listings
                  set title = $1, description_html = $2, price = $3, category = $4,
                      categories = $5, updated_at = now()
                where id = $6'
        using v_title, v_description, v_price, v_category, v_categories, v_listing.id;
    else
      update public.listings
      set title = v_title, description_html = v_description, price = v_price,
          category = v_category, updated_at = now()
      where id = v_listing.id;
    end if;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (
      v_agent.id, v_user, 'update_listing',
      jsonb_build_object('listing_id', v_listing.id),
      jsonb_build_object(
        'title', v_listing.title,
        'price', v_listing.price,
        'description_html', v_listing.description_html,
        'category', v_listing.category
      ),
      jsonb_build_object(
        'title', v_title,
        'price', v_price,
        'description_html', v_description,
        'category', v_category
      ),
      'İlan düzenlendi'
    );

    return jsonb_build_object(
      'ok', true,
      'listing_id', v_listing.id,
      'title', v_title,
      'price', v_price,
      'category', v_category
    );
  end if;

  -- ---- delete_listing ----
  if v_action = 'delete_listing' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli';
    end if;

    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;

    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;
    if v_listing.status = 'removed' then
      raise exception 'Bu ilan zaten silinmiş';
    end if;

    update public.listings
    set status = 'removed', updated_at = now()
    where id = v_listing.id;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (
      v_agent.id, v_user, 'delete_listing',
      jsonb_build_object('listing_id', v_listing.id, 'title', v_listing.title),
      jsonb_build_object('status', v_listing.status),
      jsonb_build_object('status', 'removed'),
      'İlan silindi'
    );

    return jsonb_build_object('ok', true, 'listing_id', v_listing.id, 'deleted', true);
  end if;

  -- ---- update_price (v1) ----
  if v_action = 'update_price' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli (önce list_my_listings çağır)';
    end if;
    if (v_payload ->> 'price') is null then
      raise exception 'price gerekli';
    end if;

    begin
      v_price := (v_payload ->> 'price')::numeric;
    exception when others then
      raise exception 'price sayı olmalı';
    end;

    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;

    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;
    if v_listing.status <> 'active' then
      raise exception 'Bu ilan yayında değil (durum: %)', v_listing.status;
    end if;
    if v_price < 0 or v_price > 50000000 then
      raise exception 'Fiyat 0 ile 50.000.000 arasında olmalı';
    end if;
    if v_agent.price_floor is not null and v_price < v_agent.price_floor then
      raise exception 'Fiyat taban sınırın altında (en az %)', v_agent.price_floor;
    end if;
    if v_agent.price_ceiling is not null and v_price > v_agent.price_ceiling then
      raise exception 'Fiyat tavan sınırın üstünde (en fazla %)', v_agent.price_ceiling;
    end if;

    update public.listings
    set price = v_price, updated_at = now()
    where id = v_listing.id;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (
      v_agent.id, v_user, 'update_price',
      jsonb_build_object('listing_id', v_listing.id, 'title', v_listing.title),
      jsonb_build_object('price', v_listing.price),
      jsonb_build_object('price', v_price),
      'Fiyat güncellendi'
    );

    return jsonb_build_object(
      'ok', true,
      'listing_id', v_listing.id,
      'title', v_listing.title,
      'old_price', v_listing.price,
      'new_price', v_price
    );
  end if;

  -- ---- renew_listing (v1) ----
  if v_action = 'renew_listing' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli';
    end if;

    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;

    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;
    if v_listing.status = 'removed' then
      raise exception 'Silinmiş ilan yenilenemez';
    end if;

    update public.listings
    set created_at = now(), status = 'active', updated_at = now()
    where id = v_listing.id;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (
      v_agent.id, v_user, 'renew_listing',
      jsonb_build_object('listing_id', v_listing.id, 'title', v_listing.title),
      jsonb_build_object('created_at', v_listing.created_at),
      jsonb_build_object('created_at', now()),
      'İlan yenilendi'
    );

    return jsonb_build_object('ok', true, 'listing_id', v_listing.id, 'expires_at', now() + interval '15 days');
  end if;

  -- ---- list_messages (v1) ----
  if v_action = 'list_messages' then
    if (v_payload ->> 'conversation_id') is not null then
      v_conv_id := (v_payload ->> 'conversation_id')::uuid;

      select * into v_conv from public.conversations
      where id = v_conv_id and (user_a = v_user or user_b = v_user);

      if not found then
        raise exception 'Sohbet bulunamadı';
      end if;

      select coalesce(
        jsonb_agg(
          jsonb_build_object(
            'message_id', m.id,
            'from_me', m.sender_id = v_user,
            'body', m.body,
            'created_at', m.created_at
          )
          order by m.created_at desc
        ),
        '[]'::jsonb
      )
      into v_result
      from (
        select * from public.messages
        where conversation_id = v_conv_id
        order by created_at desc
        limit 20
      ) m;

      return jsonb_build_object('ok', true, 'conversation_id', v_conv_id, 'messages', v_result);
    end if;

    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'conversation_id', c.id,
          'with_user', p.username,
          'last_message_at', c.last_message_at,
          'unread', (
            select count(*) from public.messages m
            where m.conversation_id = c.id and m.sender_id <> v_user and m.read_at is null
          ),
          'last_message', (
            select m.body from public.messages m
            where m.conversation_id = c.id
            order by m.created_at desc
            limit 1
          )
        )
        order by c.last_message_at desc
      ),
      '[]'::jsonb
    )
    into v_result
    from (
      select * from public.conversations
      where user_a = v_user or user_b = v_user
      order by last_message_at desc
      limit 25
    ) c
    join public.profiles p on p.id = case when c.user_a = v_user then c.user_b else c.user_a end;

    return jsonb_build_object('ok', true, 'conversations', v_result);
  end if;

  -- ---- list_needs_reply: cevap bekleyen sohbetler (AI kendi metnini yazar) ----
  if v_action = 'list_needs_reply' then
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'conversation_id', x.conversation_id,
          'with_user', x.username,
          'last_message', x.body,
          'minutes_ago', floor(extract(epoch from (now() - x.created_at)) / 60)::int
        )
        order by x.created_at desc
      ),
      '[]'::jsonb
    )
    into v_result
    from (
      select c.id as conversation_id, p.username, m.body, m.created_at
      from public.conversations c
      join lateral (
        select * from public.messages
        where conversation_id = c.id
        order by created_at desc
        limit 1
      ) m on true
      join public.profiles p on p.id = m.sender_id
      where (c.user_a = v_user or c.user_b = v_user)
        and m.sender_id <> v_user
        and m.created_at > now() - interval '3 days'
        and not exists (
          select 1 from public.messages r
          where r.conversation_id = c.id
            and r.sender_id = v_user
            and r.created_at > m.created_at
        )
      order by m.created_at desc
      limit 15
    ) x;

    return jsonb_build_object('ok', true, 'count', jsonb_array_length(v_result), 'conversations', v_result);
  end if;

  -- ---- auto_reply_run: hazır metinle otomatik cevap ----
  if v_action = 'auto_reply_run' then
    select enabled, template, cooldown_minutes
    into v_row
    from public.ai_auto_reply
    where user_id = v_user;

    if not found or v_row.enabled is not true then
      return jsonb_build_object('ok', true, 'sent', 0, 'reason', 'Otomatik cevap kapalı');
    end if;

    v_template := v_row.template;
    v_cooldown := coalesce(v_row.cooldown_minutes, 60);

    select coalesce(
      jsonb_agg(
        jsonb_build_object('conversation_id', y.conversation_id, 'with_user', y.username)
      ),
      '[]'::jsonb
    )
    into v_result
    from (
      select c.id as conversation_id, p.username
      from public.conversations c
      join lateral (
        select * from public.messages
        where conversation_id = c.id
        order by created_at desc
        limit 1
      ) m on true
      join public.profiles p on p.id = m.sender_id
      where (c.user_a = v_user or c.user_b = v_user)
        and m.sender_id <> v_user
        and m.created_at > now() - interval '3 days'
        and not exists (
          select 1 from public.messages r
          where r.conversation_id = c.id
            and r.sender_id = v_user
            and r.created_at > m.created_at
        )
        and not exists (
          select 1 from public.ai_audit a
          where a.user_id = v_user
            and a.action = 'auto_reply'
            and a.payload ->> 'conversation_id' = c.id::text
            and a.created_at > now() - (v_cooldown || ' minutes')::interval
        )
      order by m.created_at desc
      limit 10
    ) y;

    v_count := 0;
    for v_row in
      select * from jsonb_to_recordset(v_result)
        as t(conversation_id uuid, with_user text)
    loop
      v_body := replace(v_template, '{isim}', coalesce(v_row.with_user, ''));
      v_body := replace(v_body, '{ad}', coalesce(v_row.with_user, ''));
      if char_length(btrim(v_body)) < 1 then
        continue;
      end if;

      insert into public.messages (conversation_id, sender_id, body)
      values (v_row.conversation_id, v_user, left(v_body, 2000));

      update public.conversations set last_message_at = now() where id = v_row.conversation_id;

      insert into public.ai_audit (agent_id, user_id, action, payload, new_value, result)
      values (
        v_agent.id, v_user, 'auto_reply',
        jsonb_build_object('conversation_id', v_row.conversation_id),
        jsonb_build_object('body', left(v_body, 300)),
        'Otomatik cevap gönderildi'
      );

      v_count := v_count + 1;
    end loop;

    return jsonb_build_object('ok', true, 'sent', v_count, 'conversations', v_result);
  end if;

  -- ---- reply_message (v1) ----
  if v_action = 'reply_message' then
    if (v_payload ->> 'conversation_id') is null then
      raise exception 'conversation_id gerekli (önce list_messages çağır)';
    end if;
    v_body := btrim(coalesce(v_payload ->> 'text', ''));
    if char_length(v_body) < 1 then
      raise exception 'Mesaj metni boş olamaz';
    end if;
    if char_length(v_body) > 2000 then
      raise exception 'Mesaj en fazla 2000 karakter olabilir';
    end if;

    v_conv_id := (v_payload ->> 'conversation_id')::uuid;

    select * into v_conv from public.conversations
    where id = v_conv_id and (user_a = v_user or user_b = v_user);

    if not found then
      raise exception 'Sohbet bulunamadı';
    end if;

    select count(*) into v_count from public.messages
    where conversation_id = v_conv_id
      and sender_id = v_user
      and created_at > now() - interval '10 minutes';
    if v_count >= 10 then
      raise exception 'Bu sohbete çok hızlı mesaj gönderiliyor, biraz bekle';
    end if;

    insert into public.messages (conversation_id, sender_id, body)
    values (v_conv_id, v_user, v_body);

    update public.conversations set last_message_at = now() where id = v_conv_id;

    insert into public.ai_audit (agent_id, user_id, action, payload, new_value, result)
    values (
      v_agent.id, v_user, 'reply_message',
      jsonb_build_object('conversation_id', v_conv_id),
      jsonb_build_object('body', left(v_body, 500)),
      'Mesaj gönderildi'
    );

    return jsonb_build_object('ok', true, 'conversation_id', v_conv_id, 'sent', true);
  end if;

  -- ---- list_orders (v1) ----
  if v_action = 'list_orders' then
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'sale_id', s.id,
          'listing_title', l.title,
          'role', case when s.seller_id = v_user then 'seller' else 'buyer' end,
          'status', s.status,
          'created_at', s.created_at
        )
        order by s.created_at desc
      ),
      '[]'::jsonb
    )
    into v_result
    from (
      select * from public.sales
      where seller_id = v_user or buyer_id = v_user
      order by created_at desc
      limit 30
    ) s
    left join public.listings l on l.id = s.listing_id;

    return jsonb_build_object('ok', true, 'orders', v_result);
  end if;

  raise exception 'Bilinmeyen işlem: %. Geçerli işlemler: whoami, list_my_listings, list_messages, list_orders, update_price, renew_listing, reply_message, create_listing, update_listing, delete_listing, list_needs_reply, auto_reply_run', v_action;
end;
$$;

grant execute on function public.ai_action(text, text, jsonb) to anon, authenticated;

-- ---------- 5) GERİ AL (yeni işlemler dahil) ----------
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

    update public.listings
    set title = coalesce(v_row.old_value ->> 'title', title),
        price = coalesce((v_row.old_value ->> 'price')::numeric, price),
        description_html = coalesce(v_row.old_value ->> 'description_html', description_html),
        category = coalesce(v_row.old_value ->> 'category', category),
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

-- ---------- 6) GÜNLÜK: yeni işlemler geri alınabilir ----------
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
              'create_listing', 'update_listing', 'delete_listing'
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

-- ---------- 7) HIZLI KONTROL ----------
-- select public.ai_action('cpm_ai_...', 'list_needs_reply', '{}'::jsonb);
-- select public.ai_action('cpm_ai_...', 'auto_reply_run', '{}'::jsonb);
