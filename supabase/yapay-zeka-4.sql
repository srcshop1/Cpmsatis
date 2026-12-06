-- =============================================================
--  YAPAY ZEKÂ DEVRİ — v4  (GENİŞ KOMUT SETİ)
--  v1 + v2 + v3 çalıştırıldıktan sonra çalıştır. Tekrar çalıştırılabilir.
--
--  Yeni izinler: edit_profile, manage_orders, bulk_edit, read_stats
--  Yeni komutlar (hepsi panelden onaysız çalışır):
--    help, list_listing, list_categories, list_favorites, my_stats,
--    list_conversations, read_conversation, mark_conversation_read,
--    update_listing_details, set_listing_images, add_listing_images,
--    remove_listing_image, set_listing_status, bulk_status, bulk_price,
--    restore_listing, duplicate_listing, auto_reply_config,
--    approve_sale, decline_sale, update_profile
-- =============================================================

-- ---------- 1) İZİN LİSTESİ GENİŞLEDİ ----------
create or replace function public.ai_scope_list()
returns text[]
language sql
immutable
as $$
  select array[
    'read_listings', 'update_price', 'renew_listing',
    'read_messages', 'reply_message', 'read_orders',
    'create_listing', 'edit_listing', 'delete_listing', 'auto_reply',
    'edit_profile', 'manage_orders', 'bulk_edit', 'read_stats'
  ]::text[];
$$;

-- ---------- 2) GENİŞ KAPI ----------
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
  v_user uuid;
  v_action text := lower(btrim(coalesce(p_action, '')));
  v_payload jsonb := coalesce(p_payload, '{}'::jsonb);
  v_need text;
  v_label text;
  v_listing public.listings;
  v_conv public.conversations;
  v_sale public.sales;
  v_images text[];
  v_body text;
  v_title text;
  v_price numeric;
  v_status text;
  v_ids uuid[];
  v_count integer;
  v_old jsonb;
  v_new jsonb;
  v_out jsonb;
  v_mutating boolean := false;
begin
  -- ---- anahtar ----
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
  v_user := v_agent.user_id;

  -- ---- v2 komutları: eski kapıya devret ----
  if v_action in (
    'whoami', 'list_my_listings', 'list_messages', 'list_orders',
    'update_price', 'renew_listing', 'reply_message',
    'create_listing', 'update_listing', 'delete_listing',
    'list_needs_reply', 'auto_reply_run', 'auto_reply_all'
  ) then
    return public.ai_action_core(p_token, p_action, p_payload);
  end if;

  -- ---- yeni komutlar için gereken izin ----
  if v_action = 'help' or v_action = 'commands' or v_action = 'komutlar' then
    v_need := null;
  elsif v_action = 'list_listing' or v_action = 'list_categories' or v_action = 'list_favorites' then
    v_need := 'read_listings';
  elsif v_action = 'my_stats' then
    v_need := 'read_stats';
  elsif v_action in ('list_conversations', 'read_conversation', 'mark_conversation_read') then
    v_need := 'read_messages';
  elsif v_action in (
    'set_listing_images', 'add_listing_images', 'remove_listing_image',
    'update_listing_details', 'set_listing_status', 'restore_listing'
  ) then
    v_need := 'edit_listing';
  elsif v_action = 'duplicate_listing' then
    v_need := 'create_listing';
  elsif v_action in ('bulk_status', 'bulk_price') then
    v_need := 'bulk_edit';
  elsif v_action in ('approve_sale', 'decline_sale') then
    v_need := 'manage_orders';
  elsif v_action = 'auto_reply_config' then
    v_need := 'auto_reply';
  elsif v_action = 'update_profile' then
    v_need := 'edit_profile';
  elsif v_action = 'read_profile' then
    v_need := 'read_listings';
  elsif v_action = 'send_message' then
    v_need := 'reply_message';
  else
    raise exception 'Bilinmeyen işlem: %. "help" komutu tüm listeyi verir.', v_action;
  end if;

  if v_need is not null and not (v_need = any (v_agent.scopes)) then
    v_label := case v_need
      when 'read_listings' then 'ilan okuma'
      when 'edit_listing' then 'ilan düzenleme'
      when 'create_listing' then 'ilan oluşturma'
      when 'read_messages' then 'mesaj okuma'
      when 'bulk_edit' then 'toplu düzenleme'
      when 'manage_orders' then 'satış yönetimi'
      when 'edit_profile' then 'profil düzenleme'
      when 'read_stats' then 'istatistik okuma'
      when 'auto_reply' then 'otomatik cevap'
      else v_need
    end;
    raise exception 'Bu anahtarın % izni yok. Panelden yeni anahtar oluşturup bu izni seç.', v_label;
  end if;

  v_mutating := v_action in (
    'set_listing_images', 'add_listing_images', 'remove_listing_image',
    'update_listing_details', 'set_listing_status', 'restore_listing',
    'duplicate_listing', 'bulk_status', 'bulk_price',
    'approve_sale', 'decline_sale', 'auto_reply_config', 'update_profile'
  );

  -- ---- günlük limit ----
  if v_mutating then
    select count(*) into v_count from public.ai_audit
    where agent_id = v_agent.id and created_at > now() - interval '24 hours'
      and action <> 'auto_reply';
    if v_count >= coalesce(v_agent.daily_limit, 20) then
      raise exception 'Günlük işlem limiti doldu (%). Yarın tekrar dene ya da panelden limiti artır.', v_count;
    end if;
  end if;

  -- ================= YARDIM =================
  if v_action in ('help', 'commands', 'komutlar') then
    return jsonb_build_object(
      'ok', true,
      'scopes', to_jsonb(v_agent.scopes),
      'commands', jsonb_build_array(
        'help', 'whoami', 'list_my_listings', 'list_listing', 'list_categories',
        'list_favorites', 'my_stats',
        'list_messages', 'list_conversations', 'read_conversation', 'list_needs_reply',
        'mark_conversation_read', 'reply_message', 'send_message',
        'auto_reply_config', 'auto_reply_run',
        'list_orders', 'approve_sale', 'decline_sale',
        'create_listing', 'update_listing', 'update_listing_details',
        'set_listing_images', 'add_listing_images', 'remove_listing_image',
        'update_price', 'bulk_price', 'set_listing_status', 'bulk_status',
        'restore_listing', 'duplicate_listing', 'renew_listing', 'delete_listing',
        'read_profile', 'update_profile'
      ),
      'notes', jsonb_build_array(
        'Fotoğraflar https URL listesi olarak verilir (en fazla 6).',
        'create_listing / update_listing payload içinde "images" dizisi de kabul eder.',
        'Satış onayı ve reddi manage_orders izni ister.',
        'bulk_price / bulk_status yalnızca kendi ilanlarında çalışır.'
      )
    );
  end if;

  -- ================= İLAN OKUMA =================
  if v_action = 'list_listing' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli';
    end if;
    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;
    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;
    return jsonb_build_object(
      'ok', true,
      'listing', jsonb_build_object(
        'listing_id', v_listing.id, 'title', v_listing.title, 'price', v_listing.price,
        'category', v_listing.category, 'status', v_listing.status,
        'images', to_jsonb(v_listing.images),
        'description', coalesce(v_listing.description_html, ''),
        'created_at', v_listing.created_at, 'updated_at', v_listing.updated_at
      )
    );
  end if;

  if v_action = 'list_categories' then
    return jsonb_build_object(
      'ok', true,
      'categories', jsonb_build_array(
        jsonb_build_object('key', 'cpm1', 'name', 'CPM 1'),
        jsonb_build_object('key', 'cpm2', 'name', 'CPM 2'),
        jsonb_build_object('key', 'takas', 'name', 'Takas'),
        jsonb_build_object('key', 'satilik', 'name', 'Satılık'),
        jsonb_build_object('key', 'cizim', 'name', 'Çizim'),
        jsonb_build_object('key', 'krom', 'name', 'Krom')
      )
    );
  end if;

  if v_action = 'list_favorites' then
    select coalesce(jsonb_agg(
      jsonb_build_object(
        'listing_id', l.id, 'title', l.title, 'price', l.price,
        'status', l.status, 'seller', p.username
      ) order by f.created_at desc
    ), '[]'::jsonb)
    into v_out
    from public.listing_favorites f
    join public.listings l on l.id = f.listing_id
    left join public.profiles p on p.id = l.seller_id
    where f.user_id = v_user;
    return jsonb_build_object('ok', true, 'favorites', v_out);
  end if;

  if v_action = 'my_stats' then
    return jsonb_build_object(
      'ok', true,
      'stats', jsonb_build_object(
        'listings_active', (select count(*) from public.listings where seller_id = v_user and status = 'active'),
        'listings_sold', (select count(*) from public.listings where seller_id = v_user and status = 'sold'),
        'listings_hidden', (select count(*) from public.listings where seller_id = v_user and status = 'hidden'),
        'listings_total', (select count(*) from public.listings where seller_id = v_user and status <> 'removed'),
        'unread_messages', (
          select count(*) from public.messages m
          join public.conversations c on c.id = m.conversation_id
          where (c.user_a = v_user or c.user_b = v_user) and m.sender_id <> v_user and m.read_at is null
        ),
        'open_chats', (
          select count(*) from public.conversations
          where (user_a = v_user or user_b = v_user) and last_message_at > now() - interval '30 days'
        ),
        'sales_approved', (select count(*) from public.sales where seller_id = v_user and status = 'approved'),
        'sales_pending', (select count(*) from public.sales where seller_id = v_user and status in ('pending_buyer', 'confirmed')),
        'revenue_approved', coalesce((
          select sum(l.price) from public.sales s
          join public.listings l on l.id = s.listing_id
          where s.seller_id = v_user and s.status = 'approved'
        ), 0),
        'favorites_received', coalesce((
          select sum(favorite_count) from public.listings where seller_id = v_user
        ), 0)
      )
    );
  end if;

  -- ================= MESAJLAR =================
  if v_action = 'list_conversations' then
    select coalesce(jsonb_agg(row_data order by last_at desc), '[]'::jsonb) into v_out
    from (
      select jsonb_build_object(
        'conversation_id', c.id,
        'with', (select username from public.profiles where id = case when c.user_a = v_user then c.user_b else c.user_a end),
        'listing', (select title from public.listings where id = c.listing_id),
        'last_message_at', c.last_message_at,
        'last_message', (
          select left(m.body, 160) from public.messages m
          where m.conversation_id = c.id order by m.created_at desc limit 1
        )
      ) as row_data, c.last_message_at as last_at
      from public.conversations c
      where c.user_a = v_user or c.user_b = v_user
      order by c.last_message_at desc
      limit 25
    ) t;
    return jsonb_build_object('ok', true, 'conversations', v_out);
  end if;

  if v_action = 'read_conversation' then
    if (v_payload ->> 'conversation_id') is null then
      raise exception 'conversation_id gerekli';
    end if;
    select * into v_conv from public.conversations
    where id = (v_payload ->> 'conversation_id')::uuid and (user_a = v_user or user_b = v_user);
    if not found then
      raise exception 'Sohbet bulunamadı ya da tarafı değilsin';
    end if;
    select coalesce(jsonb_agg(
      jsonb_build_object(
        'from_me', m.sender_id = v_user,
        'sender', (select username from public.profiles where id = m.sender_id),
        'body', m.body,
        'created_at', m.created_at
      ) order by m.created_at
    ), '[]'::jsonb)
    into v_out
    from (
      select * from public.messages where conversation_id = v_conv.id
      order by created_at desc limit 40
    ) m;
    return jsonb_build_object(
      'ok', true, 'conversation_id', v_conv.id,
      'listing', (select title from public.listings where id = v_conv.listing_id),
      'messages', v_out
    );
  end if;

  if v_action = 'mark_conversation_read' then
    if (v_payload ->> 'conversation_id') is null then
      raise exception 'conversation_id gerekli';
    end if;
    if not exists (
      select 1 from public.conversations
      where id = (v_payload ->> 'conversation_id')::uuid and (user_a = v_user or user_b = v_user)
    ) then
      raise exception 'Sohbet bulunamadı ya da tarafı değilsin';
    end if;
    update public.messages set read_at = now()
    where conversation_id = (v_payload ->> 'conversation_id')::uuid
      and sender_id <> v_user and read_at is null;
    get diagnostics v_count = row_count;
    return jsonb_build_object('ok', true, 'marked', v_count);
  end if;

  if v_action = 'send_message' then
    return public.ai_action_core(
      p_token, 'reply_message',
      jsonb_build_object(
        'conversation_id', v_payload ->> 'conversation_id',
        'text', coalesce(v_payload ->> 'text', v_payload ->> 'body')
      )
    );
  end if;

  -- ================= OTOMATİK CEVAP AYARI =================
  if v_action = 'auto_reply_config' then
    v_body := btrim(coalesce(v_payload ->> 'template', v_payload ->> 'text', ''));
    v_status := lower(coalesce(v_payload ->> 'enabled', 'true'));
    if v_status not in ('true', 'false', '1', '0') then
      raise exception 'enabled alanı true ya da false olmalı';
    end if;
    if (v_status in ('true', '1')) and char_length(v_body) < 5 then
      raise exception 'Otomatik cevap metni en az 5 karakter olmalı';
    end if;
    if char_length(v_body) > 1000 then
      raise exception 'Otomatik cevap metni en fazla 1000 karakter olabilir';
    end if;
    if (v_payload ->> 'listing_id') is not null then
      if not exists (
        select 1 from public.listings
        where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user
      ) then
        raise exception 'Seçilen ilan bulunamadı ya da sana ait değil';
      end if;
    end if;

    insert into public.ai_auto_reply (user_id, enabled, template, cooldown_minutes, listing_id, trigger_on_message, updated_at)
    values (
      v_user,
      v_status in ('true', '1'),
      v_body,
      coalesce((v_payload ->> 'cooldown')::integer, 60),
      (v_payload ->> 'listing_id')::uuid,
      coalesce((v_payload ->> 'trigger')::boolean, true),
      now()
    )
    on conflict (user_id) do update
      set enabled = excluded.enabled,
          template = excluded.template,
          cooldown_minutes = excluded.cooldown_minutes,
          listing_id = excluded.listing_id,
          trigger_on_message = excluded.trigger_on_message,
          updated_at = now();

    insert into public.ai_audit (agent_id, user_id, action, payload, result)
    values (v_agent.id, v_user, 'auto_reply_config',
      jsonb_build_object('enabled', v_status in ('true', '1'), 'listing_id', v_payload ->> 'listing_id'),
      'Otomatik cevap ayarı güncellendi');

    return jsonb_build_object(
      'ok', true,
      'enabled', v_status in ('true', '1'),
      'template', v_body,
      'listing_id', v_payload ->> 'listing_id'
    );
  end if;

  -- ================= SATIŞLAR =================
  if v_action in ('approve_sale', 'decline_sale') then
    if (v_payload ->> 'sale_id') is null then
      raise exception 'sale_id gerekli';
    end if;
    select * into v_sale from public.sales
    where id = (v_payload ->> 'sale_id')::uuid and seller_id = v_user;
    if not found then
      raise exception 'Satış bulunamadı ya da satıcısı değilsin';
    end if;
    if v_sale.status = 'approved' and v_action = 'approve_sale' then
      raise exception 'Bu satış zaten onaylanmış';
    end if;
    if v_sale.status = 'declined' and v_action = 'decline_sale' then
      raise exception 'Bu satış zaten reddedilmiş';
    end if;

    if v_action = 'approve_sale' then
      update public.sales set status = 'approved', approved_at = now() where id = v_sale.id;
    else
      update public.sales set status = 'declined' where id = v_sale.id;
    end if;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (v_agent.id, v_user, v_action,
      jsonb_build_object('sale_id', v_sale.id, 'listing_id', v_sale.listing_id),
      jsonb_build_object('status', v_sale.status),
      jsonb_build_object('status', case when v_action = 'approve_sale' then 'approved' else 'declined' end),
      case when v_action = 'approve_sale' then 'Satış onaylandı' else 'Satış reddedildi' end);

    return jsonb_build_object('ok', true, 'sale_id', v_sale.id, 'status', case when v_action = 'approve_sale' then 'approved' else 'declined' end);
  end if;

  -- ================= PROFİL =================
  if v_action = 'read_profile' then
    return jsonb_build_object('ok', true, 'profile', (
      select jsonb_build_object(
        'username', p.username, 'bio', p.bio, 'avatar_url', p.avatar_url,
        'rating', p.rating, 'review_count', p.review_count, 'sales_count', p.sales_count,
        'verified_seller', p.verified_seller, 'created_at', p.created_at
      ) from public.profiles p where p.id = v_user
    ));
  end if;

  if v_action = 'update_profile' then
    if (v_payload ->> 'bio') is null and (v_payload ->> 'avatar_url') is null then
      raise exception 'Güncellenecek alan yok (bio ya da avatar_url)';
    end if;
    if v_payload ->> 'bio' is not null and char_length(v_payload ->> 'bio') > 400 then
      raise exception 'Biyografi en fazla 400 karakter olabilir';
    end if;
    if v_payload ->> 'avatar_url' is not null and (v_payload ->> 'avatar_url') !~* '^https?://' then
      raise exception 'Avatar bağlantısı https ile başlamalı';
    end if;

    update public.profiles
    set bio = coalesce(v_payload ->> 'bio', bio),
        avatar_url = coalesce(v_payload ->> 'avatar_url', avatar_url),
        updated_at = now()
    where id = v_user;

    insert into public.ai_audit (agent_id, user_id, action, payload, result)
    values (v_agent.id, v_user, 'update_profile',
      jsonb_build_object('bio', v_payload ->> 'bio', 'avatar_url', v_payload ->> 'avatar_url'),
      'Profil güncellendi');

    return jsonb_build_object('ok', true);
  end if;

  -- ================= İLAN FOTOĞRAFLARI =================
  if v_action in ('set_listing_images', 'add_listing_images') then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli';
    end if;
    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;
    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;

    if jsonb_typeof(v_payload -> 'images') = 'array' then
      select coalesce(array_agg(x order by ord), '{}'::text[]) into v_images
      from (
        select x, ord from jsonb_array_elements_text(v_payload -> 'images') with ordinality as t(x, ord)
        where x ~* '^https?://' and char_length(x) <= 600
      ) t;
    else
      v_images := '{}'::text[];
    end if;

    if v_action = 'add_listing_images' and coalesce(array_length(v_images, 1), 0) > 0 then
      v_images := (
        select coalesce(array_agg(x), '{}'::text[])
        from (
          select distinct x from unnest(coalesce(v_listing.images, '{}'::text[]) || v_images) as x
        ) t
      );
    end if;

    if coalesce(array_length(v_images, 1), 0) > 6 then
      raise exception 'En fazla 6 fotoğraf olabilir (şu an %).', array_length(v_images, 1);
    end if;

    update public.listings set images = v_images, updated_at = now() where id = v_listing.id;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (v_agent.id, v_user, 'set_listing_images',
      jsonb_build_object('listing_id', v_listing.id, 'title', v_listing.title),
      jsonb_build_object('images', to_jsonb(coalesce(v_listing.images, '{}'::text[]))),
      jsonb_build_object('images', to_jsonb(v_images)),
      'Fotoğraflar güncellendi');
    update public.ai_agents set last_used_at = now() where id = v_agent.id;

    return jsonb_build_object('ok', true, 'listing_id', v_listing.id, 'title', v_listing.title, 'images', to_jsonb(v_images));
  end if;

  if v_action = 'remove_listing_image' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli';
    end if;
    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;
    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;

    if (v_payload ->> 'url') is not null then
      select coalesce(array_agg(x), '{}'::text[]) into v_images
      from unnest(coalesce(v_listing.images, '{}'::text[])) as x
      where x <> (v_payload ->> 'url');
    elsif (v_payload ->> 'index') is not null then
      select coalesce(array_agg(x order by ord), '{}'::text[]) into v_images
      from unnest(coalesce(v_listing.images, '{}'::text[])) with ordinality as t(x, ord)
      where ord <> (v_payload ->> 'index')::bigint;
    else
      raise exception 'url ya da index gerekli';
    end if;

    if coalesce(array_length(v_images, 1), 0) = coalesce(array_length(coalesce(v_listing.images, '{}'::text[]), 1), 0) then
      raise exception 'Kaldırılacak fotoğraf bulunamadı';
    end if;

    update public.listings set images = v_images, updated_at = now() where id = v_listing.id;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (v_agent.id, v_user, 'set_listing_images',
      jsonb_build_object('listing_id', v_listing.id, 'title', v_listing.title),
      jsonb_build_object('images', to_jsonb(coalesce(v_listing.images, '{}'::text[]))),
      jsonb_build_object('images', to_jsonb(v_images)),
      'Fotoğraf kaldırıldı');

    return jsonb_build_object('ok', true, 'listing_id', v_listing.id, 'images', to_jsonb(v_images));
  end if;

  -- ================= İLAN DÜZENLEME =================
  if v_action = 'update_listing_details' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli';
    end if;
    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;
    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;

    -- Kısıtlı alanlarla (fiyat) taban/tavan kontrolü
    if (v_payload ->> 'price') is not null then
      v_price := (v_payload ->> 'price')::numeric;
      if v_agent.price_floor is not null and v_price < v_agent.price_floor then
        raise exception 'Bu anahtar % altına fiyat yazamaz', v_agent.price_floor;
      end if;
      if v_agent.price_ceiling is not null and v_price > v_agent.price_ceiling then
        raise exception 'Bu anahtar % üstüne fiyat yazamaz', v_agent.price_ceiling;
      end if;
    end if;

    v_old := jsonb_build_object(
      'title', v_listing.title, 'price', v_listing.price,
      'category', v_listing.category,
      'description_html', v_listing.description_html,
      'images', to_jsonb(coalesce(v_listing.images, '{}'::text[]))
    );

    update public.listings
    set title = coalesce(nullif(btrim(coalesce(v_payload ->> 'title', '')), ''), title),
        price = coalesce((v_payload ->> 'price')::numeric, price),
        category = coalesce(nullif(lower(coalesce(v_payload ->> 'category', '')), ''), category),
        description_html = coalesce(v_payload ->> 'description', description_html),
        updated_at = now()
    where id = v_listing.id;

    if jsonb_typeof(v_payload -> 'images') = 'array' then
      select coalesce(array_agg(x order by ord), '{}'::text[]) into v_images
      from (
        select x, ord from jsonb_array_elements_text(v_payload -> 'images') with ordinality as t(x, ord)
        where x ~* '^https?://' and char_length(x) <= 600
      ) t;
      if coalesce(array_length(v_images, 1), 0) > 6 then
        raise exception 'En fazla 6 fotoğraf olabilir';
      end if;
      update public.listings set images = v_images where id = v_listing.id;
    end if;

    select * into v_listing from public.listings where id = v_listing.id;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (v_agent.id, v_user, 'update_listing',
      jsonb_build_object('listing_id', v_listing.id, 'title', v_listing.title),
      v_old,
      jsonb_build_object(
        'title', v_listing.title, 'price', v_listing.price,
        'category', v_listing.category,
        'description_html', v_listing.description_html,
        'images', to_jsonb(coalesce(v_listing.images, '{}'::text[]))
      ),
      'İlan düzenlendi');

    return jsonb_build_object(
      'ok', true, 'listing_id', v_listing.id, 'title', v_listing.title,
      'price', v_listing.price, 'category', v_listing.category, 'status', v_listing.status,
      'images', to_jsonb(coalesce(v_listing.images, '{}'::text[]))
    );
  end if;

  if v_action = 'set_listing_status' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli';
    end if;
    v_status := lower(coalesce(v_payload ->> 'status', ''));
    if v_status not in ('active', 'hidden', 'sold') then
      raise exception 'status active, hidden ya da sold olmalı (silme için delete_listing kullan)';
    end if;
    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;
    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;

    update public.listings set status = v_status, updated_at = now() where id = v_listing.id;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (v_agent.id, v_user, 'status',
      jsonb_build_object('listing_id', v_listing.id, 'title', v_listing.title),
      jsonb_build_object('status', v_listing.status),
      jsonb_build_object('status', v_status),
      'İlan durumu değişti');

    return jsonb_build_object('ok', true, 'listing_id', v_listing.id, 'status', v_status);
  end if;

  if v_action = 'restore_listing' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli';
    end if;
    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;
    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;

    update public.listings set status = 'active', updated_at = now() where id = v_listing.id;

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (v_agent.id, v_user, 'status',
      jsonb_build_object('listing_id', v_listing.id, 'title', v_listing.title),
      jsonb_build_object('status', v_listing.status),
      jsonb_build_object('status', 'active'),
      'İlan yayına alındı');

    return jsonb_build_object('ok', true, 'listing_id', v_listing.id, 'status', 'active');
  end if;

  if v_action = 'duplicate_listing' then
    if (v_payload ->> 'listing_id') is null then
      raise exception 'listing_id gerekli';
    end if;
    select * into v_listing from public.listings
    where id = (v_payload ->> 'listing_id')::uuid and seller_id = v_user;
    if not found then
      raise exception 'İlan bulunamadı ya da sana ait değil';
    end if;
    v_title := btrim(coalesce(v_payload ->> 'title', v_listing.title || ' (kopya)'));
    if char_length(v_title) < 5 or char_length(v_title) > 72 then
      raise exception 'Kopya başlığı 5-72 karakter olmalı';
    end if;

    insert into public.listings (seller_id, title, description_html, price, category, images, status)
    values (v_user, v_title, v_listing.description_html, v_listing.price, v_listing.category,
            coalesce(v_listing.images, '{}'::text[]), 'hidden')
    returning * into v_listing;

    insert into public.ai_audit (agent_id, user_id, action, payload, new_value, result)
    values (v_agent.id, v_user, 'create_listing',
      jsonb_build_object('listing_id', v_listing.id, 'title', v_listing.title, 'copy_of', v_payload ->> 'listing_id'),
      jsonb_build_object('title', v_listing.title, 'status', 'hidden'),
      'İlan kopyalandı (gizli)');

    return jsonb_build_object('ok', true, 'listing_id', v_listing.id, 'title', v_listing.title, 'status', 'hidden');
  end if;

  -- ================= TOPLU İŞLEMLER =================
  if v_action = 'bulk_status' then
    v_status := lower(coalesce(v_payload ->> 'status', ''));
    if v_status not in ('active', 'hidden', 'sold') then
      raise exception 'status active, hidden ya da sold olmalı';
    end if;
    if jsonb_typeof(v_payload -> 'listing_ids') = 'array' then
      select array_agg(x::uuid) into v_ids
      from jsonb_array_elements_text(v_payload -> 'listing_ids') as x;
    else
      select array_agg(id) into v_ids from public.listings
      where seller_id = v_user and status <> 'removed';
    end if;

    if v_ids is null or array_length(v_ids, 1) = 0 then
      raise exception 'İşlem yapılacak ilan yok';
    end if;

    update public.listings set status = v_status, updated_at = now()
    where seller_id = v_user and id = any (v_ids) and status <> 'removed';
    get diagnostics v_count = row_count;

    insert into public.ai_audit (agent_id, user_id, action, payload, new_value, result)
    values (v_agent.id, v_user, 'status',
      jsonb_build_object('bulk', true, 'listing_ids', to_jsonb(v_ids)),
      jsonb_build_object('status', v_status, 'count', v_count),
      v_count || ' ilanın durumu ' || v_status || ' yapıldı');

    return jsonb_build_object('ok', true, 'updated', v_count, 'status', v_status);
  end if;

  if v_action = 'bulk_price' then
    if (v_payload ->> 'percent') is null and (v_payload ->> 'amount') is null then
      raise exception 'percent ya da amount gerekli (ör. percent: -10)';
    end if;

    if jsonb_typeof(v_payload -> 'listing_ids') = 'array' then
      select array_agg(x::uuid) into v_ids
      from jsonb_array_elements_text(v_payload -> 'listing_ids') as x;
    else
      select array_agg(id) into v_ids from public.listings
      where seller_id = v_user and status = 'active';
    end if;

    if v_ids is null or array_length(v_ids, 1) = 0 then
      raise exception 'İşlem yapılacak ilan yok';
    end if;

    select coalesce(jsonb_object_agg(id::text, price), '{}'::jsonb) into v_old
    from public.listings where seller_id = v_user and id = any (v_ids);

    update public.listings
    set price = greatest(0, least(50000000, round(
          case
            when (v_payload ->> 'percent') is not null
              then price + (price * (v_payload ->> 'percent')::numeric / 100)
            else price + (v_payload ->> 'amount')::numeric
          end
        , 2))),
        updated_at = now()
    where seller_id = v_user and id = any (v_ids) and status <> 'removed';
    get diagnostics v_count = row_count;

    select coalesce(jsonb_object_agg(id::text, price), '{}'::jsonb) into v_new
    from public.listings where seller_id = v_user and id = any (v_ids);

    insert into public.ai_audit (agent_id, user_id, action, payload, old_value, new_value, result)
    values (v_agent.id, v_user, 'bulk_price',
      jsonb_build_object('bulk', true, 'percent', v_payload ->> 'percent', 'amount', v_payload ->> 'amount'),
      jsonb_build_object('prices', v_old),
      jsonb_build_object('prices', v_new),
      v_count || ' ilanın fiyatı güncellendi');

    return jsonb_build_object('ok', true, 'updated', v_count, 'prices', v_new);
  end if;

  raise exception 'Bilinmeyen işlem: %. "help" komutunu dene.', v_action;
end;
$$;

grant execute on function public.ai_action(text, text, jsonb) to anon, authenticated;

-- ---------- 3) GERİ AL: durum ve toplu fiyat da geri gelir ----------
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
  v_key text;
  v_value jsonb;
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

  elsif v_row.action = 'status' then
    if v_row.payload ->> 'bulk' = 'true' then
      -- toplu durum: tek tek eski duruma dönmek yerine hepsini yayına al
      update public.listings set status = coalesce(v_row.old_value ->> 'status', 'active'), updated_at = now()
      where seller_id = v_user
        and id in (select (jsonb_array_elements_text(v_row.payload -> 'listing_ids'))::uuid);
    else
      update public.listings
      set status = coalesce(v_row.old_value ->> 'status', 'active'), updated_at = now()
      where id = (v_row.payload ->> 'listing_id')::uuid and seller_id = v_user;
    end if;

  elsif v_row.action = 'bulk_price' then
    for v_key, v_value in select * from jsonb_each(v_row.old_value -> 'prices') loop
      update public.listings set price = (v_value)::text::numeric, updated_at = now()
      where id = v_key::uuid and seller_id = v_user;
    end loop;

  else
    raise exception 'Bu işlem geri alınamaz';
  end if;

  update public.ai_audit set undone = true, undone_at = now() where id = p_audit;

  return jsonb_build_object('ok', true);
end;
$$;

grant execute on function public.ai_audit_undo(uuid) to authenticated;

-- ---------- 4) GÜNLÜK LİSTESİ ----------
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
              'create_listing', 'update_listing', 'delete_listing',
              'set_listing_images', 'status', 'bulk_price'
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
