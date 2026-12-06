-- =============================================================
--  YAPAY ZEKÂ DEVRİ (AI Agent access) — v1
--  Amaç: kullanıcı, hesabı için sınırlı yetkili bir "anahtar" üretir;
--  yapay zekâ bu anahtarla public.ai_action kapısına istek atar.
--  Şifre paylaşılmaz, tarayıcı oturumu verilmez, her işlem loglanır.
--  Tekrar çalıştırılabilir: hata vermez.
-- =============================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------- 1) AJANLAR (anahtarlar) ----------
create table if not exists public.ai_agents (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  label text not null default 'Yapay zekâ',
  token_hash text not null unique,
  token_hint text not null,
  scopes text[] not null default '{}',
  daily_limit integer not null default 20,
  price_floor numeric(12, 2),
  price_ceiling numeric(12, 2),
  expires_at timestamptz,
  revoked_at timestamptz,
  calls_today integer not null default 0,
  calls_date date not null default current_date,
  last_used_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists ai_agents_user_idx on public.ai_agents (user_id, created_at desc);
create index if not exists ai_agents_hash_idx on public.ai_agents (token_hash);

alter table public.ai_agents enable row level security;

drop policy if exists "AI anahtarları kendi" on public.ai_agents;
create policy "AI anahtarları kendi" on public.ai_agents for select to authenticated
  using (user_id = auth.uid());

revoke insert, update, delete on public.ai_agents from anon, authenticated;

-- ---------- 2) İŞLEM GÜNLÜĞÜ ----------
create table if not exists public.ai_audit (
  id uuid primary key default gen_random_uuid(),
  agent_id uuid references public.ai_agents (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  action text not null,
  payload jsonb,
  old_value jsonb,
  new_value jsonb,
  result text,
  undone boolean not null default false,
  undone_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists ai_audit_user_idx on public.ai_audit (user_id, created_at desc);

alter table public.ai_audit enable row level security;

drop policy if exists "AI günlüğü kendi" on public.ai_audit;
create policy "AI günlüğü kendi" on public.ai_audit for select to authenticated
  using (user_id = auth.uid());

revoke insert, update, delete on public.ai_audit from anon, authenticated;

-- ---------- 3) YARDIMCI ----------
create or replace function public.ai_token_hash(p_token text)
returns text
language sql
immutable
as $$
  select encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
$$;

revoke all on function public.ai_token_hash(text) from public;

create or replace function public.ai_scope_list()
returns text[]
language sql
immutable
as $$
  select array[
    'read_listings', 'update_price', 'renew_listing',
    'read_messages', 'reply_message', 'read_orders'
  ]::text[];
$$;

-- ---------- 4) ANAHTAR OLUŞTUR ----------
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

  select coalesce(array_agg(distinct s), '{}'::text[]) into v_scopes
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

-- ---------- 5) ANAHTAR LİSTESİ ----------
create or replace function public.ai_agent_list()
returns jsonb
language sql
security definer
stable
set search_path = public
as $$
  select jsonb_build_object(
    'ok', true,
    'agents', coalesce(
      jsonb_agg(
        jsonb_build_object(
          'id', a.id,
          'label', a.label,
          'hint', a.token_hint,
          'scopes', a.scopes,
          'daily_limit', a.daily_limit,
          'price_floor', a.price_floor,
          'price_ceiling', a.price_ceiling,
          'expires_at', a.expires_at,
          'revoked', a.revoked_at is not null,
          'calls_today', case when a.calls_date = current_date then a.calls_today else 0 end,
          'last_used_at', a.last_used_at,
          'created_at', a.created_at
        )
        order by a.created_at desc
      ),
      '[]'::jsonb
    )
  )
  from public.ai_agents a
  where a.user_id = auth.uid();
$$;

grant execute on function public.ai_agent_list() to authenticated;

-- ---------- 6) ANAHTAR İPTAL ----------
create or replace function public.ai_agent_revoke(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_agent public.ai_agents;
begin
  if v_user is null then
    raise exception 'Bu işlem için giriş yapmalısın';
  end if;

  select * into v_agent
  from public.ai_agents
  where id = p_id and user_id = v_user and revoked_at is null;

  if not found then
    raise exception 'Anahtar bulunamadı ya da zaten iptal edilmiş';
  end if;

  update public.ai_agents set revoked_at = now() where id = p_id;

  insert into public.ai_audit (agent_id, user_id, action, result)
  values (p_id, v_user, 'revoke', 'Anahtar iptal edildi');

  return jsonb_build_object('ok', true);
end;
$$;

grant execute on function public.ai_agent_revoke(uuid) to authenticated;

-- ---------- 7) GÜNLÜK ----------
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
          'undoable', l.action in ('update_price', 'renew_listing') and not l.undone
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

-- ---------- 8) GERİ AL ----------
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
    update public.listings
    set price = v_price, updated_at = now()
    where id = v_listing.id;
  elsif v_row.action = 'renew_listing' then
    update public.listings
    set created_at = (v_row.old_value ->> 'created_at')::timestamptz, updated_at = now()
    where id = (v_row.payload ->> 'listing_id')::uuid and seller_id = v_user;
  else
    raise exception 'Bu işlem geri alınamaz';
  end if;

  update public.ai_audit set undone = true, undone_at = now() where id = p_audit;

  return jsonb_build_object('ok', true);
end;
$$;

grant execute on function public.ai_audit_undo(uuid) to authenticated;

-- =============================================================
--  9) KAPI: ai_action — yapay zekânın tek giriş noktası
--  Çağrı: POST /rest/v1/rpc/ai_action
--  Gövde: {"p_token":"cpm_ai_...","p_action":"list_my_listings","p_payload":{}}
-- =============================================================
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

  -- Sayaç yalnızca yazma işlemlerini (fiyat, yenile, mesaj) kapsar.
  v_is_write := v_action in ('update_price', 'renew_listing', 'reply_message');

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

  -- ---- whoami: izin listesini ve durumu döndürür ----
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
      'commands', jsonb_build_array(
        'whoami',
        'list_my_listings',
        'list_messages',
        'list_orders',
        'update_price',
        'renew_listing',
        'reply_message'
      )
    );
  end if;

  -- ---- izin kontrolü ----
  if v_action = 'list_my_listings' and not ('read_listings' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın ilan okuma izni yok';
  end if;
  if v_action = 'update_price' and not ('update_price' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın fiyat güncelleme izni yok';
  end if;
  if v_action = 'renew_listing' and not ('renew_listing' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın ilan yenileme izni yok';
  end if;
  if v_action in ('list_messages') and not ('read_messages' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın mesaj okuma izni yok';
  end if;
  if v_action = 'reply_message' and not ('reply_message' = any (v_agent.scopes)) then
    raise exception 'Bu anahtarın mesaja cevap yazma izni yok';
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
          'categories', l.categories,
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

  -- ---- update_price ----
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

  -- ---- renew_listing ----
  if v_action = 'renew_listing' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli';
    end if;

    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;

    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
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

  -- ---- list_messages ----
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

  -- ---- reply_message ----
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

    -- Aynı sohbete son 10 dakikada 10'dan fazla yapay zekâ mesajı gitmesin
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

  -- ---- list_orders ----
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

  raise exception 'Bilinmeyen işlem: %. Geçerli işlemler: whoami, list_my_listings, list_messages, list_orders, update_price, renew_listing, reply_message', v_action;
end;
$$;

grant execute on function public.ai_action(text, text, jsonb) to anon, authenticated;

-- ---------- 10) HIZLI KONTROL ----------
-- select public.ai_action('cpm_ai_...', 'whoami');
