-- ============================================================
--  CPM SATIŞ · TEK DOSYADA TAM KURULUM / ONARIM
--  Supabase > SQL Editor > New query > TAMAMINI yapıştır > Run
--  Tekrar tekrar çalıştırılabilir. Veri silmez.
--  (schema-v3 + schema-v4 + onarımlar birleşik)
-- ============================================================

-- ============================================================
--  CPM Satış · TEK SEFERLİK TAM ŞEMA (v3)
--  Supabase > SQL Editor > New query > tamamını yapıştır > Run
--  Tekrar çalıştırılabilir. schema.sql / schema-v2.sql yerine geçer.
-- ============================================================

-- ---------- 1) PROFİLLER ----------
create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  username text not null,
  email text,
  avatar_url text,
  rating numeric(3, 2) default 0,
  review_count integer not null default 0,
  sales_count integer default 0,
  last_seen_at TIMESTAMPTZ,
  bio text,
  verified_seller boolean not null default false,
  equipped_frame text,
  banned boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.profiles add column if not exists last_seen_at timestamptz;
alter table public.profiles add column if not exists bio text;
alter table public.profiles add column if not exists verified_seller boolean not null default false;
alter table public.profiles add column if not exists review_count integer not null default 0;
alter table public.profiles add column if not exists equipped_frame text;
alter table public.profiles add column if not exists banned boolean not null default false;

create unique index if not exists profiles_username_lower_idx on public.profiles (lower(username));

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, username, email)
  values (new.id,
    coalesce(nullif(new.raw_user_meta_data ->> 'username',''),
             nullif(new.raw_user_meta_data ->> 'display_name',''),
             split_part(new.email,'@',1)),
    new.email)
  on conflict (id) do nothing;
  return new;
end; $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

-- ---------- 2) KULLANICI ADIYLA GİRİŞ ----------
create or replace function public.email_for_username(uname text)
returns text language sql security definer stable set search_path = public, auth as $$
  select u.email::text
  from public.profiles p join auth.users u on u.id = p.id
  where lower(p.username) = lower(trim(uname)) limit 1;
$$;
revoke all on function public.email_for_username(text) from public;
grant execute on function public.email_for_username(text) to anon, authenticated;

-- ---------- 3) ROLLER (gizli) ----------
create table if not exists public.user_roles (
  user_id uuid primary key references auth.users (id) on delete cascade,
  role text not null check (role in ('owner','moderator')),
  granted_by uuid references auth.users (id) on delete set null,
  granted_at timestamptz not null default now()
);
alter table public.user_roles enable row level security;

create or replace function public.my_staff_role() returns text
language sql security definer stable set search_path = public as $$
  select role from public.user_roles where user_id = auth.uid() limit 1;
$$;
grant execute on function public.my_staff_role() to authenticated;

create or replace function public.is_staff() returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from public.user_roles where user_id = auth.uid());
$$;
grant execute on function public.is_staff() to authenticated;

-- ---------- 4) İLANLAR ----------
create table if not exists public.listings (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.profiles (id) on delete cascade,
  title text not null check (char_length(title) between 5 and 72),
  description_html text,
  price numeric(12,2) not null check (price >= 0 and price <= 50000000),
  category text not null check (category in ('cpm1','cpm2','takas','satilik','cizim','krom')),
  images text[] not null default '{}',
  status text not null default 'active' check (status in ('active','sold','hidden','removed')),
  featured_until timestamptz,
  featured_requested boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists listings_created_idx on public.listings (created_at desc);
create index if not exists listings_category_idx on public.listings (category);
create index if not exists listings_buyer_idx on public.listings (seller_id);

create or replace function public.touch_updated_at() returns trigger
language plpgsql as $$ begin new.updated_at = now(); return new; end; $$;

drop trigger if exists listings_touch_updated_at on public.listings;
create trigger listings_touch_updated_at before update on public.listings
for each row execute function public.touch_updated_at();

alter table public.listings enable row level security;

drop policy if exists "Satılık ilanlar herkese açık" on public.listings;
create policy "Satılık ilanlar herkese açık" on public.listings for select
  using (status = 'active' or seller_id = auth.uid() or public.is_staff());

drop policy if exists "Kullanıcı kendi ilanını açar" on public.listings;
create policy "Kullanıcı kendi ilanını açar" on public.listings for insert to authenticated
  with check (seller_id = auth.uid());

drop policy if exists "Kullanıcı kendi ilanını günceller" on public.listings;
create policy "Kullanıcı kendi ilanını günceller" on public.listings for update to authenticated
  using (seller_id = auth.uid() or public.is_staff())
  with check (seller_id = auth.uid() or public.is_staff());

drop policy if exists "Kullanıcı kendi ilanını siler" on public.listings;
create policy "Kullanıcı kendi ilanını siler" on public.listings for delete to authenticated
  using (seller_id = auth.uid() or public.is_staff());

-- ---------- 5) PROFİL GÖRÜNÜRLÜĞÜ ----------
alter table public.profiles enable row level security;

drop policy if exists "Profiller herkese açık okunur" on public.profiles;
create policy "Profiller herkese açık okunur" on public.profiles for select using (true);

drop policy if exists "Kullanıcı kendi profilini günceller" on public.profiles;
create policy "Kullanıcı kendi profilini günceller" on public.profiles for update
  using (auth.uid() = id) with check (auth.uid() = id);

-- ---------- 6) DEPOLAMA ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('listing-images','listing-images',true,8388608,
        array['image/jpeg','image/png','image/webp','image/gif'])
on conflict (id) do update set public = true, file_size_limit = 8388608;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars','avatars',true,4194304,
        array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = true, file_size_limit = 4194304;

drop policy if exists "Görseller herkese açık" on storage.objects;
create policy "Görseller herkese açık" on storage.objects for select
  using (bucket_id in ('listing-images','avatars'));

drop policy if exists "Kullanıcı kendi klasörüne yükler" on storage.objects;
create policy "Kullanıcı kendi klasörüne yükler" on storage.objects for insert to authenticated
  with check (bucket_id in ('listing-images','avatars')
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "Kullanıcı kendi görselini siler" on storage.objects;
create policy "Kullanıcı kendi görselini siler" on storage.objects for delete to authenticated
  using (bucket_id in ('listing-images','avatars')
         and (storage.foldername(name))[1] = auth.uid()::text);

-- ---------- 7) BİLDİRİMLER ----------
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null,
  title text not null,
  body text,
  link text,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists notifications_user_idx on public.notifications (user_id, created_at desc);
alter table public.notifications enable row level security;

drop policy if exists "Bildirimler kendi" on public.notifications;
create policy "Bildirimler kendi" on public.notifications for select using (user_id = auth.uid());

drop policy if exists "Bildirim güncelle kendi" on public.notifications;
create policy "Bildirim güncelle kendi" on public.notifications for update
  using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "Bildirim sil kendi" on public.notifications;
create policy "Bildirim sil kendi" on public.notifications for delete using (user_id = auth.uid());

create or replace function public.notify(p_user uuid, p_kind text, p_title text, p_body text, p_link text)
returns void language sql security definer set search_path = public as $$
  insert into public.notifications (user_id, kind, title, body, link)
  values (p_user, p_kind, p_title, p_body, p_link);
$$;
revoke all on function public.notify(uuid,text,text,text,text) from public;

-- ---------- 8) SOHBETLER ----------
create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid references public.listings (id) on delete set null,
  user_a uuid not null references public.profiles (id) on delete cascade,
  user_b uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  last_message_at timestamptz not null default now(),
  check (user_a <> user_b)
);
create index if not exists conversations_a_idx on public.conversations (user_a, last_message_at desc);
create index if not exists conversations_b_idx on public.conversations (user_b, last_message_at desc);

create table if not exists public.conversation_state (
  conversation_id uuid references public.conversations (id) on delete cascade,
  user_id uuid references public.profiles (id) on delete cascade,
  cleared_at timestamptz,
  blocked boolean not null default false,
  primary key (conversation_id, user_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations (id) on delete cascade,
  sender_id uuid not null references public.profiles (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 4000),
  listing_ref jsonb,
  reply_to jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists messages_conversation_idx on public.messages (conversation_id, created_at);

alter table public.conversations enable row level security;
alter table public.conversation_state enable row level security;
alter table public.messages enable row level security;

drop policy if exists "Sohbet taraflara açık" on public.conversations;
create policy "Sohbet taraflara açık" on public.conversations for select
  using (user_a = auth.uid() or user_b = auth.uid() or public.is_staff());

drop policy if exists "Sohbet açılabilir" on public.conversations;
create policy "Sohbet açılabilir" on public.conversations for insert to authenticated
  with check (auth.uid() in (user_a, user_b) and user_a <> user_b);

drop policy if exists "Sohbet durumu kendi" on public.conversation_state;
create policy "Sohbet durumu kendi" on public.conversation_state for select using (user_id = auth.uid());

drop policy if exists "Sohbet durumu ekle" on public.conversation_state;
create policy "Sohbet durumu ekle" on public.conversation_state for insert to authenticated
  with check (user_id = auth.uid());

drop policy if exists "Sohbet durumu güncelle" on public.conversation_state;
create policy "Sohbet durumu güncelle" on public.conversation_state for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "Mesajlar taraflara açık" on public.messages;
create policy "Mesajlar taraflara açık" on public.messages for select
  using (exists (select 1 from public.conversations c
                 where c.id = conversation_id and (c.user_a = auth.uid() or c.user_b = auth.uid()))
         or public.is_staff());

drop policy if exists "Mesaj gönderme" on public.messages;
create policy "Mesaj gönderme" on public.messages for insert to authenticated
  with check (sender_id = auth.uid()
    and exists (select 1 from public.conversations c
                where c.id = conversation_id and (c.user_a = auth.uid() or c.user_b = auth.uid())));

drop policy if exists "Mesaj silme kendi" on public.messages;
create policy "Mesaj silme kendi" on public.messages for delete to authenticated
  using (sender_id = auth.uid());

-- Mesaj gelince sohbet sırası güncellenir (bildirim gönderilmez)
create or replace function public.on_message_created() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- Sadece sohbet sırasını günceller; mesajlar bildirim kutusuna düşmez
  update public.conversations set last_message_at = now() where id = new.conversation_id;
  return new;
end; $$;

drop trigger if exists messages_notify on public.messages;
create trigger messages_notify after insert on public.messages
for each row execute function public.on_message_created();

-- ---------- 9) SATIŞLAR ----------
create table if not exists public.sales (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings (id) on delete cascade,
  seller_id uuid not null references public.profiles (id) on delete cascade,
  buyer_id uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'pending_buyer'
    check (status in ('pending_buyer','confirmed','approved','declined','cancelled')),
  auto_approve_at timestamptz not null default now() + interval '24 hours',
  buyer_confirmed_at timestamptz,
  approved_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists sales_seller_idx on public.sales (seller_id, created_at desc);
create index if not exists sales_buyer_idx on public.sales (buyer_id, created_at desc);

alter table public.sales enable row level security;

drop policy if exists "Satış taraflara açık" on public.sales;
create policy "Satış taraflara açık" on public.sales for select
  using (seller_id = auth.uid() or buyer_id = auth.uid() or public.is_staff());

drop policy if exists "Satış oluşturma" on public.sales;
create policy "Satış oluşturma" on public.sales for insert to authenticated
  with check (seller_id = auth.uid() and exists (
    select 1 from public.listings l where l.id = listing_id and l.seller_id = auth.uid()));

drop policy if exists "Satış güncelleme" on public.sales;
create policy "Satış güncelleme" on public.sales for update to authenticated
  using (seller_id = auth.uid() or buyer_id = auth.uid() or public.is_staff())
  with check (seller_id = auth.uid() or buyer_id = auth.uid() or public.is_staff());

create or replace function public.mark_sold(p_listing uuid, p_buyer uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_sale uuid; v_title text; v_seller uuid;
begin
  select title, seller_id into v_title, v_seller from public.listings where id = p_listing;
  if v_seller is null or v_seller <> auth.uid() then raise exception 'Bu ilanın sahibi değilsin'; end if;
  if p_buyer = auth.uid() then raise exception 'Kendine satış yapamazsın'; end if;

  -- Aynı alıcıyla kısa süre içinde tekrar satış bildirilemez
  if exists (
    select 1 from public.sales
    where seller_id = v_seller
      and buyer_id = p_buyer
      and created_at > now() - interval '2 hours'
  ) then
    raise exception 'Bu kişi için satış bildirimi zaten yapıldı, biraz sonra tekrar dene';
  end if;

  -- Satış bildirimleri arasında kısa bir bekleme süresi var
  if exists (
    select 1 from public.sales
    where seller_id = v_seller
      and created_at > now() - interval '2 minutes'
  ) then
    raise exception 'Çok sık satış bildirimi yapılıyor, biraz sonra tekrar dene';
  end if;

  insert into public.sales (listing_id, seller_id, buyer_id)
  values (p_listing, v_seller, p_buyer)
  returning id into v_sale;

  perform public.notify(p_buyer, 'sale', 'Satış bildirimi',
    v_title || ' ilanı için satış bildirildi. Doğru mu?', '/siparisler');
  return v_sale;
end; $$;
grant execute on function public.mark_sold(uuid, uuid) to authenticated;

create or replace function public.buyer_confirm(p_sale uuid, p_accept boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v_sale public.sales; v_title text;
begin
  select * into v_sale from public.sales where id = p_sale;
  if v_sale is null or v_sale.buyer_id <> auth.uid() then raise exception 'Yetkisiz'; end if;
  select title into v_title from public.listings where id = v_sale.listing_id;

  if p_accept then
    update public.sales set status = 'confirmed', buyer_confirmed_at = now() where id = p_sale;
    perform public.notify(v_sale.seller_id, 'sale', 'Satış onaylandı',
      v_title || ' için alıcı satışı doğruladı.', '/siparisler');
  else
    update public.sales set status = 'declined' where id = p_sale;
    perform public.notify(v_sale.seller_id, 'sale', 'Satış reddedildi',
      v_title || ' için alıcı satışı reddetti. Destek talebi açabilirsin.', '/diger/destek');
  end if;
end; $$;
grant execute on function public.buyer_confirm(uuid, boolean) to authenticated;

create or replace function public.approve_sale(p_sale uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_sale public.sales; v_title text;
begin
  select * into v_sale from public.sales where id = p_sale;
  if v_sale is null or (v_sale.buyer_id <> auth.uid() and not public.is_staff()) then raise exception 'Yetkisiz'; end if;
  if v_sale.status = 'approved' then return; end if;

  select title into v_title from public.listings where id = v_sale.listing_id;
  update public.sales set status = 'approved', approved_at = now() where id = p_sale;
  update public.profiles set sales_count = coalesce(sales_count,0) + 1 where id = v_sale.seller_id;
  perform public.notify(v_sale.seller_id, 'sale', 'Satış tamamlandı',
    v_title || ' satışı onaylandı. Başarılı işlem sayın arttı.', '/profil');
  perform public.notify(v_sale.buyer_id, 'review', 'Siparişi değerlendir',
    v_title || ' için satıcıyı değerlendir.', '/siparisler');
end; $$;
grant execute on function public.approve_sale(uuid) to authenticated;

-- 24 saatte yanıt gelmezse otomatik onay
create or replace function public.resolve_sales()
returns integer language plpgsql security definer set search_path = public as $$
declare r record; v_count int := 0;
begin
  for r in select * from public.sales where status in ('pending_buyer','confirmed') and auto_approve_at < now()
  loop
    update public.sales set status = 'approved', approved_at = now() where id = r.id;
    update public.profiles set sales_count = coalesce(sales_count,0) + 1 where id = r.seller_id;
    perform public.notify(r.buyer_id, 'review', 'Sipariş otomatik onaylandı',
      'Satış 24 saat içinde onaylanmadığı için otomatik onaylandı. Değerlendirebilirsin.', '/siparisler');
    v_count := v_count + 1;
  end loop;
  return v_count;
end; $$;
grant execute on function public.resolve_sales() to authenticated;

-- ---------- 10) DEĞERLENDİRMELER ----------
create table if not exists public.reviews (
  id uuid primary key default gen_random_uuid(),
  sale_id uuid unique references public.sales (id) on delete cascade,
  listing_id uuid references public.listings (id) on delete cascade,
  seller_id uuid not null references public.profiles (id) on delete cascade,
  buyer_id uuid not null references public.profiles (id) on delete cascade,
  satisfaction smallint not null check (satisfaction between 1 and 5),
  trust smallint not null check (trust between 1 and 5),
  communication smallint not null check (communication between 1 and 5),
  delivery smallint not null check (delivery between 1 and 5),
  overall smallint not null check (overall between 1 and 5),
  comment text,
  created_at timestamptz not null default now()
);
create index if not exists reviews_seller_idx on public.reviews (seller_id, created_at desc);
create index if not exists reviews_listing_idx on public.reviews (listing_id);

alter table public.reviews enable row level security;

drop policy if exists "Değerlendirmeler herkese açık" on public.reviews;
create policy "Değerlendirmeler herkese açık" on public.reviews for select using (true);

drop policy if exists "Değerlendirme yazma" on public.reviews;
create policy "Değerlendirme yazma" on public.reviews for insert to authenticated
  with check (buyer_id = auth.uid());

create or replace function public.after_review_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.profiles p set
    rating = (select round(avg(overall)::numeric, 2) from public.reviews where seller_id = new.seller_id),
    review_count = (select count(*) from public.reviews where seller_id = new.seller_id)
  where p.id = new.seller_id;

  perform public.notify(new.seller_id, 'review', 'Yeni değerlendirme',
    'Bir alıcı seni ' || new.overall || '/5 puanla değerlendirdi.', '/profil');
  return new;
end; $$;

drop trigger if exists reviews_after_insert on public.reviews;
create trigger reviews_after_insert after insert on public.reviews
for each row execute function public.after_review_insert();

-- ---------- 11) DESTEK TALEPLERİ ----------
create table if not exists public.support_tickets (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  title text not null,
  description text not null,
  status text not null default 'open' check (status in ('open','reviewing','closed')),
  admin_note text,
  created_at timestamptz not null default now()
);
alter table public.support_tickets enable row level security;

drop policy if exists "Talep kendi veya yetkili" on public.support_tickets;
create policy "Talep kendi veya yetkili" on public.support_tickets for select
  using (user_id = auth.uid() or public.is_staff());

drop policy if exists "Talep oluşturma" on public.support_tickets;
create policy "Talep oluşturma" on public.support_tickets for insert to authenticated
  with check (user_id = auth.uid());

drop policy if exists "Talep güncelleme yetkili" on public.support_tickets;
create policy "Talep güncelleme yetkili" on public.support_tickets for update to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---------- 12) ONAYLI SATICI BAŞVURULARI ----------
create table if not exists public.seller_applications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  note text,
  created_at timestamptz not null default now()
);
alter table public.seller_applications enable row level security;

drop policy if exists "Başvuru kendi veya yetkili" on public.seller_applications;
create policy "Başvuru kendi veya yetkili" on public.seller_applications for select
  using (user_id = auth.uid() or public.is_staff());

drop policy if exists "Başvuru oluşturma" on public.seller_applications;
create policy "Başvuru oluşturma" on public.seller_applications for insert to authenticated
  with check (user_id = auth.uid());

drop policy if exists "Başvuru güncelleme yetkili" on public.seller_applications;
create policy "Başvuru güncelleme yetkili" on public.seller_applications for update to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---------- 13) ÖNE ÇIKARMA TALEPLERİ ----------
create table if not exists public.featured_requests (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings (id) on delete cascade,
  seller_id uuid not null references public.profiles (id) on delete cascade,
  days integer not null check (days in (1,3,7)),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_at timestamptz not null default now()
);
alter table public.featured_requests enable row level security;

drop policy if exists "Öne çıkarma kendi veya yetkili" on public.featured_requests;
create policy "Öne çıkarma kendi veya yetkili" on public.featured_requests for select
  using (seller_id = auth.uid() or public.is_staff());

drop policy if exists "Öne çıkarma talep" on public.featured_requests;
create policy "Öne çıkarma talep" on public.featured_requests for insert to authenticated
  with check (seller_id = auth.uid());

drop policy if exists "Öne çıkarma güncelle yetkili" on public.featured_requests;
create policy "Öne çıkarma güncelle yetkili" on public.featured_requests for update to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---------- 14) BİLDİRİLER (şikayet) ----------
create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles (id) on delete cascade,
  reported_id uuid references public.profiles (id) on delete set null,
  conversation_id uuid references public.conversations (id) on delete set null,
  reason text not null,
  details text,
  status text not null default 'open' check (status in ('open','reviewed','closed')),
  created_at timestamptz not null default now()
);
alter table public.reports add column if not exists admin_note text;
alter table public.reports enable row level security;

drop policy if exists "Şikayet kendi veya yetkili" on public.reports;
create policy "Şikayet kendi veya yetkili" on public.reports for select
  using (reporter_id = auth.uid() or public.is_staff());

drop policy if exists "Şikayet oluşturma" on public.reports;
create policy "Şikayet oluşturma" on public.reports for insert to authenticated
  with check (reporter_id = auth.uid());

drop policy if exists "Şikayet güncelle yetkili" on public.reports;
create policy "Şikayet güncelle yetkili" on public.reports for update to authenticated
  using (public.is_staff()) with check (public.is_staff());

-- ---------- 15) TAG'LER ----------
create table if not exists public.user_tags (
  user_id uuid not null references public.profiles (id) on delete cascade,
  tag text not null check (tag in ('vip','premium','verified_seller')),
  granted_by uuid references public.profiles (id) on delete set null,
  granted_at timestamptz not null default now(),
  primary key (user_id, tag)
);
alter table public.user_tags enable row level security;

drop policy if exists "Tag herkese açık" on public.user_tags;
create policy "Tag herkese açık" on public.user_tags for select using (true);

drop policy if exists "Tag verme yetkili" on public.user_tags;
create policy "Tag verme yetkili" on public.user_tags for insert to authenticated
  with check (public.is_staff());

drop policy if exists "Tag silme yetkili" on public.user_tags;
create policy "Tag silme yetkili" on public.user_tags for delete to authenticated
  using (public.is_staff());

-- ---------- 16) DUYURULAR ----------
create table if not exists public.announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.announcements enable row level security;

drop policy if exists "Duyuru herkese açık" on public.announcements;
create policy "Duyuru herkese açık" on public.announcements for select using (true);

drop policy if exists "Duyuru yazma kurucu" on public.announcements;
create policy "Duyuru yazma kurucu" on public.announcements for insert to authenticated
  with check (public.my_staff_role() = 'owner');

-- ---------- 17) KURUCU ----------
create or replace function public.grant_owner_by_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if lower(new.email) = 'srcuveys@gmail.com' then
    insert into public.user_roles (user_id, role) values (new.id, 'owner')
    on conflict (user_id) do update set role = 'owner';
  end if;
  return new;
end; $$;

drop trigger if exists grant_owner_on_signup on auth.users;
create trigger grant_owner_on_signup after insert on auth.users
for each row execute function public.grant_owner_by_email();

insert into public.user_roles (user_id, role) select id, 'owner' from auth.users
where lower(email) = 'srcuveys@gmail.com'
on conflict (user_id) do update set role = 'owner';

-- ---------- 18) YETKİLİ İŞLEMLERİ ----------
create or replace function public.admin_set_tag(p_user uuid, p_tag text, p_remove boolean default false)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_remove then
    delete from public.user_tags where user_id = p_user and tag = p_tag;
    if p_tag = 'verified_seller' then
      update public.profiles set verified_seller = false where id = p_user;
    end if;
  else
    insert into public.user_tags (user_id, tag, granted_by)
    values (p_user, p_tag, auth.uid()) on conflict (user_id, tag) do nothing;
    if p_tag = 'verified_seller' then
      update public.profiles set verified_seller = true where id = p_user;
    end if;
  end if;
end; $$;
grant execute on function public.admin_set_tag(uuid, text, boolean) to authenticated;

create or replace function public.admin_set_role(p_user uuid, p_role text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.my_staff_role() <> 'owner' then raise exception 'Sadece kurucu rol verebilir'; end if;
  if p_role not in ('owner','moderator') then raise exception 'Geçersiz rol'; end if;
  insert into public.user_roles (user_id, role, granted_by)
  values (p_user, p_role, auth.uid())
  on conflict (user_id) do update set role = p_role;
end; $$;
grant execute on function public.admin_set_role(uuid, text) to authenticated;

-- ---------- 19) ÖNBELLEK + DOĞRULAMA ----------
-- Yeni fonksiyonların API'de hemen görünmesi için PostgREST şemasını yenile
notify pgrst, 'reload schema';

select proname as "fonksiyon", 'var' as "durum"
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('my_staff_role','is_staff','email_for_username','notify','mark_sold',
                  'buyer_confirm','approve_sale','resolve_sales','admin_set_tag','admin_set_role')
order by 1;

-- ============================================================
--  v4 EKLENTİLERİ
-- ============================================================
alter table public.listings add column if not exists categories text[] not null default '{}';
update public.listings
   set categories = array[category]
 where coalesce(array_length(categories, 1), 0) = 0;
create index if not exists listings_categories_idx on public.listings using gin (categories);

-- ---------- 2) HERKESE AÇIK YETKİLİ ETİKETİ ----------
alter table public.profiles add column if not exists staff_tag text;
alter table public.profiles drop constraint if exists profiles_staff_tag_check;
alter table public.profiles
  add constraint profiles_staff_tag_check check (staff_tag is null or staff_tag in ('owner','moderator'));

update public.profiles p
   set staff_tag = r.role
  from public.user_roles r
 where r.user_id = p.id;

-- ---------- 3) YETKİLİ FONKSİYONLARI ----------
create or replace function public.admin_set_role(p_user uuid, p_role text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.my_staff_role() <> 'owner' then raise exception 'Sadece kurucu rol verebilir'; end if;
  if p_role not in ('owner','moderator') then raise exception 'Geçersiz rol'; end if;
  insert into public.user_roles (user_id, role, granted_by)
  values (p_user, p_role, auth.uid())
  on conflict (user_id) do update set role = p_role;
  update public.profiles set staff_tag = p_role where id = p_user;
end; $$;
grant execute on function public.admin_set_role(uuid, text) to authenticated;

create or replace function public.admin_remove_role(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.my_staff_role() <> 'owner' then raise exception 'Sadece kurucu yapabilir'; end if;
  if p_user = auth.uid() then raise exception 'Kendi rolünü kaldıramazsın'; end if;
  delete from public.user_roles where user_id = p_user;
  update public.profiles set staff_tag = null where id = p_user;
end; $$;
grant execute on function public.admin_remove_role(uuid) to authenticated;

-- Ban / ban kaldır
drop function if exists public.admin_set_banned(uuid, boolean);

create or replace function public.admin_set_banned(p_user uuid, p_banned boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_user = auth.uid() then raise exception 'Kendini banlayamazsın'; end if;
  if (select role from public.user_roles where user_id = p_user) = 'owner' then
    raise exception 'Kurucu banlanamaz';
  end if;
  update public.profiles set banned = p_banned where id = p_user;
  if p_banned then
    update public.listings set status = 'hidden' where seller_id = p_user and status = 'active';
  end if;
end; $$;
grant execute on function public.admin_set_banned(uuid, boolean) to authenticated;

-- Hesabı sil (giriş hesabı + profil + ilanlar + mesajlar + tüm veriler)
drop function if exists public.admin_delete_account(uuid);

create or replace function public.admin_delete_account(p_user uuid)
returns void language plpgsql security definer set search_path = public, auth as $$
declare v_role text;
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_user = auth.uid() then raise exception 'Kendi hesabını silemezsin'; end if;

  select role into v_role from public.user_roles where user_id = p_user;
  if v_role = 'owner' then raise exception 'Kurucu hesabı silinemez'; end if;
  if v_role = 'moderator' and public.my_staff_role() <> 'owner' then
    raise exception 'Yetkili hesabını sadece kurucu silebilir';
  end if;

  -- Giriş hesabını sil: profil ve tüm veriler cascade ile gider
  begin
    delete from auth.users where id = p_user;
  exception when others then
    null;
  end;

  -- Giriş hesabı silinemediyse en azından profili kaldır
  delete from public.profiles where id = p_user;
end; $$;
grant execute on function public.admin_delete_account(uuid) to authenticated;

-- İlanı öne çıkar / gizle
create or replace function public.admin_feature_listing(p_listing uuid, p_days integer)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  update public.listings
     set featured_until = now() + make_interval(days => greatest(1, least(p_days, 30)))
   where id = p_listing;
end; $$;
grant execute on function public.admin_feature_listing(uuid, integer) to authenticated;

create or replace function public.admin_set_listing_status(p_listing uuid, p_status text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_status not in ('active','hidden','removed','sold') then raise exception 'Geçersiz durum'; end if;
  update public.listings set status = p_status where id = p_listing;
end; $$;
grant execute on function public.admin_set_listing_status(uuid, text) to authenticated;

-- ---------- 4) BANLI KULLANICI YENİ İLAN AÇAMASIN ----------
create or replace function public.block_banned_listing() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select banned from public.profiles where id = new.seller_id) then
    raise exception 'Hesabınız kısıtlandığı için ilan oluşturamazsınız';
  end if;
  return new;
end; $$;

drop trigger if exists listings_block_banned on public.listings;
create trigger listings_block_banned before insert on public.listings
for each row execute function public.block_banned_listing();

-- ---------- 4b) İLAN SÜRESİ: 15 GÜN ----------
-- Süresi dolan ilanlar listeden kalkar (sahibi "Yenile" ile tekrar yayınlar)
create or replace function public.expire_listings()
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer;
begin
  update public.listings
     set status = 'hidden'
   where status = 'active'
     and created_at < now() - interval '15 days';
  get diagnostics v_count = row_count;
  return v_count;
end; $$;
grant execute on function public.expire_listings() to anon, authenticated;

create or replace function public.renew_listing(p_listing uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (
    select 1 from public.listings where id = p_listing and seller_id = auth.uid()
  ) then
    raise exception 'Bu ilanın sahibi değilsin';
  end if;
  if (select banned from public.profiles where id = auth.uid()) then
    raise exception 'Hesabınız kısıtlandığı için ilan yenilenemez';
  end if;
  update public.listings set created_at = now(), status = 'active' where id = p_listing;
end; $$;
grant execute on function public.renew_listing(uuid) to authenticated;

-- ---------- 5) DEPOLAMA (avatar / ilan görselleri) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars','avatars',true,4194304, array['image/jpeg','image/png','image/webp','image/jpg'])
on conflict (id) do update set public = true, file_size_limit = 4194304;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('listing-images','listing-images',true,8388608,
        array['image/jpeg','image/png','image/webp','image/gif','image/jpg'])
on conflict (id) do update set public = true, file_size_limit = 8388608;

drop policy if exists "Kullanıcı kendi klasörüne yükler" on storage.objects;
create policy "Kullanıcı kendi klasörüne yükler" on storage.objects for insert to authenticated
  with check (bucket_id in ('listing-images','avatars')
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "Kullanıcı kendi görselini günceller" on storage.objects;
create policy "Kullanıcı kendi görselini günceller" on storage.objects for update to authenticated
  using (bucket_id in ('listing-images','avatars')
         and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id in ('listing-images','avatars')
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists "Görseller herkese açık" on storage.objects;
create policy "Görseller herkese açık" on storage.objects for select
  using (bucket_id in ('listing-images','avatars'));

-- ---------- 5b) DUYURU SİLME (kurucu) ----------
alter table public.announcements enable row level security;

drop policy if exists "Duyuru herkese açık" on public.announcements;
create policy "Duyuru herkese açık" on public.announcements for select using (true);

drop policy if exists "Duyuru yazma kurucu" on public.announcements;
create policy "Duyuru yazma kurucu" on public.announcements for insert to authenticated
  with check (public.my_staff_role() = 'owner');

drop policy if exists "Duyuru silme kurucu" on public.announcements;
create policy "Duyuru silme kurucu" on public.announcements for delete to authenticated
  using (public.my_staff_role() = 'owner');

-- ---------- 5c) ÇERÇEVE VERME ----------
create table if not exists public.user_frames (
  user_id uuid not null references public.profiles (id) on delete cascade,
  frame text not null check (frame in ('member','verified_seller','vip','premium','moderator','owner')),
  granted_by uuid references public.profiles (id) on delete set null,
  granted_at timestamptz not null default now(),
  primary key (user_id, frame)
);
alter table public.user_frames enable row level security;

drop policy if exists "Çerçeve herkese açık" on public.user_frames;
create policy "Çerçeve herkese açık" on public.user_frames for select using (true);
drop policy if exists "Çerçeve verme yetkili" on public.user_frames;
create policy "Çerçeve verme yetkili" on public.user_frames for insert to authenticated
  with check (public.is_staff());
drop policy if exists "Çerçeve silme yetkili" on public.user_frames;
create policy "Çerçeve silme yetkili" on public.user_frames for delete to authenticated
  using (public.is_staff());

create or replace function public.admin_set_frame(p_user uuid, p_frame text, p_remove boolean default false)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_frame not in ('member','verified_seller','vip','premium','moderator','owner') then
    raise exception 'Geçersiz çerçeve';
  end if;
  if p_remove then
    delete from public.user_frames where user_id = p_user and frame = p_frame;
  else
    insert into public.user_frames (user_id, frame, granted_by)
    values (p_user, p_frame, auth.uid())
    on conflict (user_id, frame) do nothing;
  end if;
end; $$;
grant execute on function public.admin_set_frame(uuid, text, boolean) to authenticated;

-- ---------- 5ad) ÇERÇEVE / ROZET KISITLARINI GENİŞLET ----------
-- Eski kısıtlar yalnızca 6 tag çerçevesine ve 3 rozete izin veriyordu;
-- başarı çerçeveleri ve "Güvenilir / Hızlı Teslimat / Destekçi" rozetleri hata veriyordu.
do $$
declare c record;
begin
  for c in
    select conname from pg_constraint
     where conrelid = 'public.user_frames'::regclass
       and contype = 'c'
       and pg_get_constraintdef(oid) ilike '%frame%'
  loop
    execute format('alter table public.user_frames drop constraint %I', c.conname);
  end loop;
end $$;

alter table public.user_frames
  add constraint user_frames_frame_check check (frame in (
    'member','verified_seller','vip','premium','moderator','owner',
    'ach_first_sale','ach_member_1y','ach_sales_10','ach_rating_40','ach_listings_10',
    'ach_fast_20','ach_sales_25','ach_rating_45','ach_sales_50','ach_views_1000',
    'ach_fast_5','ach_favorites_100','ach_rating_48','ach_rating_50','ach_sales_100',
    'ach_rating_100'
  ));

do $$
declare c record;
begin
  for c in
    select conname from pg_constraint
     where conrelid = 'public.user_tags'::regclass
       and contype = 'c'
       and pg_get_constraintdef(oid) ilike '%tag%'
  loop
    execute format('alter table public.user_tags drop constraint %I', c.conname);
  end loop;
end $$;

alter table public.user_tags
  add constraint user_tags_tag_check check (tag in (
    'vip','premium','verified_seller','trusted','fast','support'
  ));

-- ---------- 5ae) İLAN SÜRESİ UYARISI ----------
alter table public.listings add column if not exists expiry_notified_at timestamptz;

create or replace function public.notify_expiring_listings()
returns integer language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_count integer := 0;
begin
  for r in
    select l.id, l.seller_id, l.title
      from public.listings l
     where l.status = 'active'
       and l.created_at <= now() - interval '14 days'
       and l.created_at > now() - interval '15 days'
       and l.expiry_notified_at is null
  loop
    perform public.notify(
      r.seller_id,
      'listing',
      'İlanının süresi doluyor',
      r.title || ' ilanının süresi yarın doluyor. Tek dokunuşla yenile.',
      '/ilan/goruntule?id=' || r.id
    );
    update public.listings set expiry_notified_at = now() where id = r.id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end; $$;
grant execute on function public.notify_expiring_listings() to authenticated;

-- Yenilenen ilanda uyarı yeniden kurulsun
create or replace function public.renew_listing(p_listing uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_created timestamptz;
begin
  select created_at into v_created
    from public.listings where id = p_listing and seller_id = auth.uid();

  if v_created is null then
    raise exception 'Bu ilanın sahibi değilsin';
  end if;
  if public.ban_active(auth.uid()) then
    raise exception 'Hesabın askıda olduğu için ilan yenilenemez';
  end if;
  if v_created > now() - interval '14 days' then
    raise exception 'İlanın süresi dolmadan yenileyemezsin. Son 1 gün kaldığında yenileyebilirsin.';
  end if;

  update public.listings
     set created_at = now(),
         status = 'active',
         expired_at = null,
         expiry_notified_at = null,
         featured_requested = false
   where id = p_listing;
end; $$;
grant execute on function public.renew_listing(uuid) to authenticated;



-- ---------- 5d) YETKİLİ BİLDİRİMİ + KAYIT SİLME ----------
drop policy if exists "Bildirim ekle yetkili" on public.notifications;
create policy "Bildirim ekle yetkili" on public.notifications for insert to authenticated
  with check (public.is_staff());

drop policy if exists "Bildirim silme yetkili" on public.notifications;
create policy "Bildirim silme yetkili" on public.notifications for delete to authenticated
  using (public.is_staff());

create or replace function public.admin_notify(
  p_user uuid,
  p_title text,
  p_body text default null,
  p_link text default null,
  p_kind text default 'staff'
)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if coalesce(btrim(p_title), '') = '' then raise exception 'Başlık gerekli'; end if;
  insert into public.notifications (user_id, kind, title, body, link)
  values (
    p_user,
    coalesce(nullif(btrim(p_kind), ''), 'staff'),
    left(btrim(p_title), 120),
    p_body,
    p_link
  );
end; $$;
grant execute on function public.admin_notify(uuid, text, text, text, text) to authenticated;

drop policy if exists "Talep silme yetkili" on public.support_tickets;
create policy "Talep silme yetkili" on public.support_tickets for delete to authenticated
  using (public.is_staff());

drop policy if exists "Başvuru silme yetkili" on public.seller_applications;
create policy "Başvuru silme yetkili" on public.seller_applications for delete to authenticated
  using (public.is_staff());

drop policy if exists "Öne çıkarma silme yetkili" on public.featured_requests;
create policy "Öne çıkarma silme yetkili" on public.featured_requests for delete to authenticated
  using (public.is_staff());

-- ---------- 5e) MESAJ OKUNDU + PUAN DÜZELTME ----------
alter table public.messages add column if not exists read_at timestamptz;

drop policy if exists "Mesaj okundu işaretle" on public.messages;
create policy "Mesaj okundu işaretle" on public.messages for update to authenticated
  using (
    sender_id <> auth.uid()
    and exists (select 1 from public.conversations c
                where c.id = conversation_id and (c.user_a = auth.uid() or c.user_b = auth.uid()))
  )
  with check (
    sender_id <> auth.uid()
    and exists (select 1 from public.conversations c
                where c.id = conversation_id and (c.user_a = auth.uid() or c.user_b = auth.uid()))
  );

-- Değerlendirmesi olmayan kullanıcı 5 yıldız görünmesin
alter table public.profiles alter column rating set default 0;
update public.profiles p
   set rating = coalesce(
         (select round(avg(r.overall)::numeric, 2) from public.reviews r where r.seller_id = p.id),
         0
       ),
       review_count = (select count(*) from public.reviews r where r.seller_id = p.id);

-- ---------- 5f) MESAJ YANITI (ALINTI) ----------
alter table public.messages add column if not exists reply_to jsonb;

-- ---------- 5g) KULLANICI ENGELLEME ----------
create table if not exists public.user_blocks (
  blocker_id uuid not null references public.profiles (id) on delete cascade,
  blocked_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id)
);
alter table public.user_blocks enable row level security;

drop policy if exists "Engel kendi" on public.user_blocks;
create policy "Engel kendi" on public.user_blocks for select to authenticated
  using (blocker_id = auth.uid() or blocked_id = auth.uid());
drop policy if exists "Engel ekle kendi" on public.user_blocks;
create policy "Engel ekle kendi" on public.user_blocks for insert to authenticated
  with check (blocker_id = auth.uid() and blocked_id <> auth.uid());
drop policy if exists "Engel sil kendi" on public.user_blocks;
create policy "Engel sil kendi" on public.user_blocks for delete to authenticated
  using (blocker_id = auth.uid());

create or replace function public.is_blocked_between(p_a uuid, p_b uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from public.user_blocks
    where (blocker_id = p_a and blocked_id = p_b)
       or (blocker_id = p_b and blocked_id = p_a)
  );
$$;
grant execute on function public.is_blocked_between(uuid, uuid) to authenticated;

drop policy if exists "Mesaj gönderme" on public.messages;
create policy "Mesaj gönderme" on public.messages for insert to authenticated
  with check (
    sender_id = auth.uid()
    and exists (
      select 1 from public.conversations c
      where c.id = conversation_id
        and (c.user_a = auth.uid() or c.user_b = auth.uid())
        and not public.is_blocked_between(c.user_a, c.user_b)
    )
  );

-- ---------- 5h) TEK SOHBET + BİLDİRİM TEKRARINI ÖNLE ----------
-- Aynı iki kişi arasındaki çift sohbetleri tek sohbete indir
with ranked as (
  select id,
         first_value(id) over (
           partition by least(user_a, user_b), greatest(user_a, user_b)
           order by created_at, id
         ) as keep_id
  from public.conversations
)
update public.messages m
   set conversation_id = r.keep_id
  from ranked r
 where m.conversation_id = r.id
   and r.id <> r.keep_id;

with ranked as (
  select id,
         first_value(id) over (
           partition by least(user_a, user_b), greatest(user_a, user_b)
           order by created_at, id
         ) as keep_id
  from public.conversations
)
delete from public.conversations c
 using ranked r
 where c.id = r.id
   and r.id <> r.keep_id;

create unique index if not exists conversations_pair_uniq
  on public.conversations (least(user_a, user_b), greatest(user_a, user_b));

-- Aynı bildirim 1 gün içinde ikinci kez eklenmesin
create or replace function public.notify(p_user uuid, p_kind text, p_title text, p_body text, p_link text)
returns void language sql security definer set search_path = public as $$
  insert into public.notifications (user_id, kind, title, body, link)
  select p_user, p_kind, p_title, p_body, p_link
  where not exists (
    select 1 from public.notifications n
    where n.user_id = p_user
      and n.kind = p_kind
      and n.title is not distinct from p_title
      and n.body is not distinct from p_body
      and n.link is not distinct from p_link
      and n.created_at > now() - interval '1 day'
  );
$$;
revoke all on function public.notify(uuid,text,text,text,text) from public;

-- ---------- 5i) DEĞERLENDİRMEYE CEVAP ----------
alter table public.reviews add column if not exists reply text;
alter table public.reviews add column if not exists replied_at timestamptz;

create or replace function public.reply_review(p_review uuid, p_reply text)
returns void language plpgsql security definer set search_path = public as $$
declare v_buyer uuid; v_seller uuid; v_title text;
begin
  if coalesce(btrim(p_reply), '') = '' then raise exception 'Cevap boş olamaz'; end if;

  select buyer_id, seller_id into v_buyer, v_seller from public.reviews where id = p_review;
  if v_seller is null or v_seller <> auth.uid() then raise exception 'Yetkisiz'; end if;

  update public.reviews
     set reply = left(btrim(p_reply), 500),
         replied_at = now()
   where id = p_review;

  select username into v_title from public.profiles where id = v_seller;
  perform public.notify(v_buyer, 'review', 'Değerlendirmene yanıt geldi',
           coalesce(v_title, 'Satıcı') || ' değerlendirmene cevap yazdı.', '/profil');
end; $$;
grant execute on function public.reply_review(uuid, text) to authenticated;

-- ---------- 5j) YETKİLİ: DEĞERLENDİRME KALDIRMA ----------
create or replace function public.admin_delete_review(p_review uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_seller uuid; v_by text;
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;

  select seller_id into v_seller from public.reviews where id = p_review;
  if v_seller is null then raise exception 'Değerlendirme bulunamadı'; end if;

  delete from public.reviews where id = p_review;

  update public.profiles p set
    rating = (select round(avg(r.overall)::numeric, 2) from public.reviews r where r.seller_id = v_seller),
    review_count = (select count(*) from public.reviews r where r.seller_id = v_seller)
  where p.id = v_seller;

  select username into v_by from public.profiles where id = auth.uid();
  perform public.notify(v_seller, 'review', 'Değerlendirme kaldırıldı',
    coalesce(v_by, 'Yetkili') || ' bir değerlendirmeni kaldırdı.', '/profil');
end; $$;
grant execute on function public.admin_delete_review(uuid) to authenticated;

create or replace function public.admin_clear_reviews(p_user uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer := 0;
begin
  if public.my_staff_role() is distinct from 'owner' then raise exception 'Yetkisiz'; end if;

  delete from public.reviews where seller_id = p_user;
  get diagnostics v_count = row_count;

  update public.profiles p set
    rating = (select round(avg(r.overall)::numeric, 2) from public.reviews r where r.seller_id = p_user),
    review_count = (select count(*) from public.reviews r where r.seller_id = p_user)
  where p.id = p_user;

  if v_count > 0 then
    perform public.notify(p_user, 'review', 'Değerlendirmeler kaldırıldı',
      'Profilindeki değerlendirmeler yetkili tarafından kaldırıldı.', '/profil');
  end if;
  return v_count;
end; $$;
grant execute on function public.admin_clear_reviews(uuid) to authenticated;

-- ---------- 5k) KURUCU: PROFİL DÜZENLEME ----------
create or replace function public.admin_set_sales_count(p_user uuid, p_count integer)
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer; v_ok boolean;
begin
  if public.my_staff_role() is distinct from 'owner' then raise exception 'Yetkisiz'; end if;

  v_count := greatest(0, least(999999, coalesce(p_count, 0)));
  update public.profiles set sales_count = v_count where id = p_user;
  v_ok := found;
  if not v_ok then raise exception 'Kullanıcı bulunamadı'; end if;

  perform public.notify(p_user, 'staff', 'Profilin güncellendi',
    'Başarılı işlem sayın ' || v_count || ' olarak düzenlendi.', '/profil');
  return v_count;
end; $$;
grant execute on function public.admin_set_sales_count(uuid, integer) to authenticated;

create or replace function public.admin_sync_sales_count(p_user uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer := 0;
begin
  if public.my_staff_role() is distinct from 'owner' then raise exception 'Yetkisiz'; end if;

  select count(*) into v_count from public.sales
   where seller_id = p_user and status = 'approved';

  update public.profiles set sales_count = v_count where id = p_user;
  return v_count;
end; $$;
grant execute on function public.admin_sync_sales_count(uuid) to authenticated;

-- ---------- 5l) MESAJ GÖNDERME (SUNUCU TARAFI YEDEK) ----------
create or replace function public.send_message(
  p_conversation uuid,
  p_body text,
  p_listing_ref jsonb default null,
  p_reply_to jsonb default null
) returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_me uuid := auth.uid(); v_body text;
begin
  if v_me is null then raise exception 'Oturum gerekli'; end if;

  if not exists (
    select 1 from public.conversations c
     where c.id = p_conversation and (c.user_a = v_me or c.user_b = v_me)
  ) then
    raise exception 'Bu sohbete mesaj gönderemiyorsun';
  end if;

  v_body := btrim(coalesce(p_body, ''));
  if v_body = '' then raise exception 'Mesaj boş olamaz'; end if;

  insert into public.messages (conversation_id, sender_id, body, listing_ref, reply_to)
  values (p_conversation, v_me, left(v_body, 4000), p_listing_ref, p_reply_to)
  returning id into v_id;

  return v_id;
end; $$;
grant execute on function public.send_message(uuid, text, jsonb, jsonb) to authenticated;

-- ---------- 5m) CANLI MESAJ (REALTIME) ----------
-- NOT: ALTER PUBLICATION plpgsql içinde doğrudan çalışmaz, EXECUTE gerekir.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
       where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'messages'
    ) then
      execute 'alter publication supabase_realtime add table public.messages';
    end if;
  end if;
exception when others then
  -- Realtime kurulamazsa mesajlaşma yine çalışır (yoklama devrede)
  null;
end $$;

-- ---------- 5o) YETKİLİ: SOHBETİ TAMAMEN TEMİZLE ----------
create or replace function public.admin_clear_conversation(p_conversation uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer := 0; v_a uuid; v_b uuid; v_by text;
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;

  select user_a, user_b into v_a, v_b from public.conversations where id = p_conversation;
  if v_a is null then raise exception 'Sohbet bulunamadı'; end if;

  delete from public.messages where conversation_id = p_conversation;
  get diagnostics v_count = row_count;

  update public.conversations set last_message_at = now() where id = p_conversation;

  select username into v_by from public.profiles where id = auth.uid();

  perform public.notify(v_a, 'staff', 'Sohbet temizlendi',
    coalesce(v_by, 'Yetkili') || ' bu sohbetin mesajlarını temizledi.', '/mesajlar');
  if v_b is distinct from v_a then
    perform public.notify(v_b, 'staff', 'Sohbet temizlendi',
      coalesce(v_by, 'Yetkili') || ' bu sohbetin mesajlarını temizledi.', '/mesajlar');
  end if;

  return v_count;
end; $$;
grant execute on function public.admin_clear_conversation(uuid) to authenticated;

-- ---------- 5p) DEĞERLENDİRME SİLİNİNCE PUAN DÜZELTME ----------
create or replace function public.after_review_delete()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.profiles p set
    rating = (select round(avg(r.overall)::numeric, 2) from public.reviews r where r.seller_id = old.seller_id),
    review_count = (select count(*) from public.reviews r where r.seller_id = old.seller_id)
  where p.id = old.seller_id;
  return old;
end; $$;

drop trigger if exists reviews_after_delete on public.reviews;
create trigger reviews_after_delete after delete on public.reviews
for each row execute function public.after_review_delete();

-- Mevcut kayıtları bir kez düzelt (puanı kalmış ama değerlendirmesi silinmiş profiller)
update public.profiles p set
  rating = (select round(avg(r.overall)::numeric, 2) from public.reviews r where r.seller_id = p.id),
  review_count = (select count(*) from public.reviews r where r.seller_id = p.id)
where coalesce(p.review_count, 0) <> (
        select count(*) from public.reviews r where r.seller_id = p.id
      )
   or (select count(*) from public.reviews r where r.seller_id = p.id) = 0
      and coalesce(p.rating, 0) <> 0;

-- ---------- 6) ÖNBELLEK ----------
notify pgrst, 'reload schema';

-- ---------- 5r) İLAN: GÖRÜNTÜLENME + FAVORİ ----------
alter table public.listings add column if not exists view_count integer not null default 0;
alter table public.listings add column if not exists favorite_count integer not null default 0;

create table if not exists public.listing_favorites (
  user_id uuid not null references public.profiles (id) on delete cascade,
  listing_id uuid not null references public.listings (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, listing_id)
);
create index if not exists listing_favorites_listing_idx
  on public.listing_favorites (listing_id);

alter table public.listing_favorites enable row level security;

drop policy if exists listing_favorites_read on public.listing_favorites;
create policy listing_favorites_read on public.listing_favorites
  for select using (user_id = auth.uid() or public.is_staff());

drop policy if exists listing_favorites_add on public.listing_favorites;
create policy listing_favorites_add on public.listing_favorites
  for insert with check (user_id = auth.uid());

drop policy if exists listing_favorites_remove on public.listing_favorites;
create policy listing_favorites_remove on public.listing_favorites
  for delete using (user_id = auth.uid());

-- Favori sayısını ilanın üzerinde tut
create or replace function public.sync_listing_favorite_count()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_listing uuid;
begin
  v_listing := coalesce(new.listing_id, old.listing_id);
  update public.listings l
     set favorite_count = (select count(*) from public.listing_favorites f where f.listing_id = v_listing)
   where l.id = v_listing;
  return coalesce(new, old);
end; $$;

drop trigger if exists listing_favorites_count on public.listing_favorites;
create trigger listing_favorites_count
  after insert or delete on public.listing_favorites
  for each row execute function public.sync_listing_favorite_count();

-- Görüntülenme sayacı (giriş yapmadan da çalışır)
create or replace function public.increment_listing_view(p_listing uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer;
begin
  update public.listings
     set view_count = coalesce(view_count, 0) + 1
   where id = p_listing
  returning view_count into v_count;
  return coalesce(v_count, 0);
end; $$;
grant execute on function public.increment_listing_view(uuid) to anon, authenticated;

-- Favoriye ekle / çıkar (true = eklendi)
create or replace function public.toggle_listing_favorite(p_listing uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare v_exists boolean;
begin
  if auth.uid() is null then raise exception 'Favorilemek için giriş yapmalısın'; end if;

  select exists(
    select 1 from public.listing_favorites
     where user_id = auth.uid() and listing_id = p_listing
  ) into v_exists;

  if v_exists then
    delete from public.listing_favorites
     where user_id = auth.uid() and listing_id = p_listing;
    return false;
  end if;

  insert into public.listing_favorites (user_id, listing_id)
  values (auth.uid(), p_listing)
  on conflict (user_id, listing_id) do nothing;
  return true;
end; $$;
grant execute on function public.toggle_listing_favorite(uuid) to authenticated;

-- ---------- 5s) FİYAT GEÇMİŞİ / ROZET / NOTLAR / YANIT SÜRESİ ----------
-- Fiyat düşünce eski fiyat saklanır (ilan altında "fiyat düştü" etiketi)
alter table public.listings add column if not exists previous_price numeric;
alter table public.listings add column if not exists price_dropped_at timestamptz;

create or replace function public.track_listing_price()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.price is distinct from old.price and new.price < coalesce(old.price, 0) then
    new.previous_price := old.price;
    new.price_dropped_at := now();
  end if;
  return new;
end; $$;

drop trigger if exists listings_track_price on public.listings;
create trigger listings_track_price before update of price on public.listings
for each row execute function public.track_listing_price();

-- Yetkili notları (panelde kullanıcı hakkında)
create table if not exists public.user_notes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  author_id uuid references public.profiles (id) on delete set null,
  body text not null,
  created_at timestamptz not null default now()
);
create index if not exists user_notes_user_idx on public.user_notes (user_id, created_at desc);
alter table public.user_notes enable row level security;

drop policy if exists user_notes_read on public.user_notes;
create policy user_notes_read on public.user_notes for select using (public.is_staff());

drop policy if exists user_notes_write on public.user_notes;
create policy user_notes_write on public.user_notes for insert with check (public.is_staff());

drop policy if exists user_notes_delete on public.user_notes;
create policy user_notes_delete on public.user_notes for delete using (public.is_staff());

-- Bildiri önceliği
alter table public.reports add column if not exists priority text not null default 'normal';
update public.reports set priority = 'normal' where priority is null;

-- Satıcının ortalama yanıt süresi (dakika)
create or replace function public.seller_response_minutes(p_user uuid)
returns integer language sql security definer set search_path = public as $$
  with m as (
    select conversation_id, sender_id, created_at,
           lag(sender_id) over (partition by conversation_id order by created_at) as prev_sender,
           lag(created_at) over (partition by conversation_id order by created_at) as prev_at
    from public.messages
    where created_at > now() - interval '120 days'
  ), r as (
    select extract(epoch from (created_at - prev_at)) / 60.0 as mins
    from m
    where sender_id = p_user
      and prev_sender is not null
      and prev_sender <> p_user
      and extract(epoch from (created_at - prev_at)) between 0 and 259200
  )
  select case when count(*) = 0 then null else round(avg(mins))::int end from r;
$$;
grant execute on function public.seller_response_minutes(uuid) to anon, authenticated;

-- ---------- 5t) İNDİRİMLİ FİYAT (aylık hak) ----------
-- Fiyat geçmişi otomatik takibi kapatıldı; indirim artık elle ve kontenjanlı.
drop trigger if exists listings_track_price on public.listings;
drop function if exists public.track_listing_price();

create table if not exists public.listing_discounts (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings (id) on delete cascade,
  seller_id uuid not null references public.profiles (id) on delete cascade,
  old_price numeric not null,
  new_price numeric not null,
  created_at timestamptz not null default now()
);
create index if not exists listing_discounts_seller_idx
  on public.listing_discounts (seller_id, created_at desc);
create index if not exists listing_discounts_listing_idx
  on public.listing_discounts (listing_id);

alter table public.listing_discounts enable row level security;

drop policy if exists listing_discounts_read on public.listing_discounts;
create policy listing_discounts_read on public.listing_discounts
  for select using (seller_id = auth.uid() or public.is_staff());

-- Aylık indirim hakkı: herkes 2, premium 4, VIP 6, moderatör 6, kurucu sınırsız (-1)
create or replace function public.my_discount_limit()
returns integer language plpgsql security definer set search_path = public as $$
declare v_role text;
begin
  if auth.uid() is null then return 0; end if;

  select role into v_role from public.user_roles where user_id = auth.uid();
  if v_role = 'owner' then return -1; end if;
  if v_role = 'moderator' then return 6; end if;

  if exists (select 1 from public.user_tags where user_id = auth.uid() and tag = 'vip') then
    return 6;
  end if;
  if exists (select 1 from public.user_tags where user_id = auth.uid() and tag = 'premium') then
    return 4;
  end if;
  return 2;
end; $$;
grant execute on function public.my_discount_limit() to authenticated;

-- Bu ay kaç indirim kullandım?
create or replace function public.my_discount_usage()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_limit integer; v_used integer;
begin
  if auth.uid() is null then
    return jsonb_build_object('limit', 0, 'used', 0, 'remaining', 0);
  end if;

  v_limit := public.my_discount_limit();
  select count(*) into v_used
    from public.listing_discounts
   where seller_id = auth.uid()
     and created_at >= date_trunc('month', now());

  return jsonb_build_object(
    'limit', v_limit,
    'used', v_used,
    'remaining', case when v_limit < 0 then null else greatest(0, v_limit - v_used) end
  );
end; $$;
grant execute on function public.my_discount_usage() to authenticated;

-- İndirimi uygula (hakkı düşer)
create or replace function public.apply_listing_discount(p_listing uuid, p_price numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_row record;
  v_limit integer;
  v_used integer;
  v_old numeric;
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısın'; end if;

  select id, seller_id, price, previous_price into v_row
    from public.listings where id = p_listing;
  if v_row is null then raise exception 'İlan bulunamadı'; end if;
  if v_row.seller_id <> auth.uid() then
    raise exception 'Sadece kendi ilanına indirim yapabilirsin';
  end if;
  if p_price is null or p_price < 0 then raise exception 'Geçersiz fiyat'; end if;

  v_old := coalesce(v_row.previous_price, v_row.price);
  if p_price >= v_old then
    raise exception 'İndirimli fiyat eski fiyattan düşük olmalı';
  end if;

  v_limit := public.my_discount_limit();
  select count(*) into v_used
    from public.listing_discounts
   where seller_id = auth.uid()
     and created_at >= date_trunc('month', now());

  if v_limit >= 0 and v_used >= v_limit then
    raise exception 'Bu ayki indirim hakkın doldu';
  end if;

  update public.listings
     set price = p_price,
         previous_price = v_old,
         price_dropped_at = now()
   where id = p_listing;

  insert into public.listing_discounts (listing_id, seller_id, old_price, new_price)
  values (p_listing, auth.uid(), v_old, p_price);

  return jsonb_build_object(
    'limit', v_limit,
    'used', v_used + 1,
    'remaining', case when v_limit < 0 then null else greatest(0, v_limit - v_used - 1) end
  );
end; $$;
grant execute on function public.apply_listing_discount(uuid, numeric) to authenticated;

-- İndirimi geri al (hak geri gelmez)
create or replace function public.cancel_listing_discount(p_listing uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısın'; end if;
  update public.listings
     set price = coalesce(previous_price, price),
         previous_price = null,
         price_dropped_at = null
   where id = p_listing and seller_id = auth.uid();
  if not found then raise exception 'İlan bulunamadı'; end if;
end; $$;
grant execute on function public.cancel_listing_discount(uuid) to authenticated;

-- Eski otomatik fiyat geçmişi kayıtlarını temizle (yanlış indirim görünmesin)
update public.listings set previous_price = null, price_dropped_at = null
 where price_dropped_at is not null
   and not exists (select 1 from public.listing_discounts d where d.listing_id = listings.id);

-- ---------- 5u) SAHTE DEĞERLENDİRME KORUMASI ----------
alter table public.reviews add column if not exists status text not null default 'approved';
alter table public.reviews add column if not exists flag_reason text;
update public.reviews set status = 'approved' where status is null;

-- Herkes yalnız onaylı değerlendirmeleri görür (şüpheliler yetkiliye görünür)
drop policy if exists "Değerlendirmeler herkese açık" on public.reviews;
create policy "Değerlendirmeler herkese açık" on public.reviews for select
  using (status = 'approved' or buyer_id = auth.uid() or seller_id = auth.uid() or public.is_staff());

-- Puanı yalnız onaylı değerlendirmelerden hesapla
create or replace function public.recalc_seller_rating(p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.profiles p set
    rating = (select round(avg(r.overall)::numeric, 2) from public.reviews r
               where r.seller_id = p_user and r.status = 'approved'),
    review_count = (select count(*) from public.reviews r
                     where r.seller_id = p_user and r.status = 'approved')
  where p.id = p_user;
end; $$;
grant execute on function public.recalc_seller_rating(uuid) to authenticated;

-- Değerlendirme yazılırken kontrol: onaylı satış, hesap yaşı, sıklık
create or replace function public.guard_review()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_age interval;
  v_pair integer;
  v_day integer;
  v_flags text[] := '{}';
begin
  if new.sale_id is null then
    raise exception 'Değerlendirme için onaylanmış satış gerekir';
  end if;

  if not exists (
    select 1 from public.sales s
     where s.id = new.sale_id
       and s.seller_id = new.seller_id
       and s.buyer_id = new.buyer_id
       and s.status = 'approved'
  ) then
    raise exception 'Sadece onaylanmış satıştan sonra değerlendirme yapılabilir';
  end if;

  select now() - created_at into v_age from public.profiles where id = new.buyer_id;
  if v_age is null then raise exception 'Alıcı bulunamadı'; end if;
  if v_age < interval '2 days' then
    raise exception 'Hesabın 2 günlük olduktan sonra değerlendirme yapabilirsin';
  end if;

  select count(*) into v_pair from public.reviews
   where buyer_id = new.buyer_id and seller_id = new.seller_id
     and created_at > now() - interval '30 days';
  if v_pair > 0 then
    raise exception 'Aynı satıcıyı 30 günde yalnızca bir kez değerlendirebilirsin';
  end if;

  select count(*) into v_day from public.reviews
   where buyer_id = new.buyer_id and created_at > now() - interval '1 day';
  if v_day >= 5 then
    raise exception 'Günde en fazla 5 değerlendirme yapabilirsin';
  end if;

  if v_age < interval '30 days' then
    v_flags := array_append(v_flags, 'yeni hesap');
  end if;
  if exists (
    select 1 from public.reviews r
     where r.buyer_id = new.seller_id and r.seller_id = new.buyer_id
       and r.created_at > now() - interval '30 days'
  ) then
    v_flags := array_append(v_flags, 'karşılıklı değerlendirme');
  end if;
  if (select count(*) from public.reviews r
       where r.buyer_id = new.buyer_id and r.created_at > now() - interval '30 days') >= 6 then
    v_flags := array_append(v_flags, 'çok sık değerlendirme');
  end if;
  if (select count(*) from public.sales s
       where s.seller_id = new.seller_id and s.buyer_id = new.buyer_id
         and s.status = 'approved') > 3 then
    v_flags := array_append(v_flags, 'aynı çift çok işlem');
  end if;

  if array_length(v_flags, 1) > 0 then
    new.status := 'pending';
    new.flag_reason := array_to_string(v_flags, ', ');
  end if;

  return new;
end; $$;

drop trigger if exists reviews_guard on public.reviews;
create trigger reviews_guard before insert on public.reviews
for each row execute function public.guard_review();

-- Ekleme / silme sonrası puanı yeniden hesapla
create or replace function public.after_review_insert()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.recalc_seller_rating(new.seller_id);

  if new.status = 'approved' then
    perform public.notify(new.seller_id, 'review', 'Yeni değerlendirme',
      'Bir alıcı seni ' || new.overall || '/5 puanla değerlendirdi.', '/profil');
  end if;
  return new;
end; $$;

create or replace function public.after_review_delete()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public.recalc_seller_rating(old.seller_id);
  return old;
end; $$;

-- Yetkili: şüpheli değerlendirmeyi onayla / şüpheliye al
create or replace function public.admin_set_review_status(p_review uuid, p_status text)
returns void language plpgsql security definer set search_path = public as $$
declare v_seller uuid;
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_status not in ('approved', 'pending') then raise exception 'Geçersiz durum'; end if;

  update public.reviews
     set status = p_status,
         flag_reason = case when p_status = 'approved' then null else flag_reason end
   where id = p_review
  returning seller_id into v_seller;

  if v_seller is null then raise exception 'Değerlendirme bulunamadı'; end if;
  perform public.recalc_seller_rating(v_seller);
end; $$;
grant execute on function public.admin_set_review_status(uuid, text) to authenticated;

-- Yetkili kaldırma işlemleri de onaylı puanla çalışsın
create or replace function public.admin_delete_review(p_review uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_seller uuid; v_by text;
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;

  select seller_id into v_seller from public.reviews where id = p_review;
  if v_seller is null then raise exception 'Değerlendirme bulunamadı'; end if;

  delete from public.reviews where id = p_review;
  perform public.recalc_seller_rating(v_seller);

  select username into v_by from public.profiles where id = auth.uid();
  perform public.notify(v_seller, 'review', 'Değerlendirme kaldırıldı',
    coalesce(v_by, 'Yetkili') || ' bir değerlendirmeni kaldırdı.', '/profil');
end; $$;

create or replace function public.admin_clear_reviews(p_user uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer := 0;
begin
  if public.my_staff_role() is distinct from 'owner' then raise exception 'Yetkisiz'; end if;

  delete from public.reviews where seller_id = p_user;
  get diagnostics v_count = row_count;
  perform public.recalc_seller_rating(p_user);

  if v_count > 0 then
    perform public.notify(p_user, 'review', 'Değerlendirmeler kaldırıldı',
      'Profilindeki değerlendirmeler yetkili tarafından kaldırıldı.', '/profil');
  end if;
  return v_count;
end; $$;

-- ---------- 5v) SAHTE BAŞARILI İŞLEM KORUMASI ----------
alter table public.sales add column if not exists counted boolean not null default true;
alter table public.sales add column if not exists flag_reason text;
update public.sales set counted = true where counted is null;

-- Başarılı işlem sayısı = onaylı ve sayılan satışlar
create or replace function public.recalc_sales_count(p_user uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer;
begin
  select count(*) into v_count from public.sales
   where seller_id = p_user and status = 'approved' and counted;
  update public.profiles set sales_count = v_count where id = p_user;
  return v_count;
end; $$;
grant execute on function public.recalc_sales_count(uuid) to authenticated;

-- Satışı bitir: şüpheliyse "sayılmayan" olarak kapat
create or replace function public.settle_sale(p_sale uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_sale public.sales;
  v_age interval;
  v_pair integer;
  v_day integer;
  v_flags text[] := '{}';
  v_title text;
begin
  select * into v_sale from public.sales where id = p_sale;
  if v_sale is null then raise exception 'Satış bulunamadı'; end if;
  if v_sale.status = 'approved' then return; end if;

  select now() - created_at into v_age from public.profiles where id = v_sale.buyer_id;

  select count(*) into v_pair from public.sales
   where seller_id = v_sale.seller_id and buyer_id = v_sale.buyer_id
     and status = 'approved' and counted
     and created_at > now() - interval '30 days';

  select count(*) into v_day from public.sales
   where seller_id = v_sale.seller_id and status = 'approved' and counted
     and coalesce(approved_at, created_at) > now() - interval '1 day';

  if v_age is not null and v_age < interval '7 days' then
    v_flags := array_append(v_flags, 'alıcı hesabı yeni');
  end if;
  if v_pair >= 2 then
    v_flags := array_append(v_flags, 'aynı çift çok işlem');
  end if;
  if v_day >= 8 then
    v_flags := array_append(v_flags, 'günlük satış sınırı');
  end if;

  select title into v_title from public.listings where id = v_sale.listing_id;

  update public.sales
     set status = 'approved',
         approved_at = now(),
         counted = (coalesce(array_length(v_flags, 1), 0) = 0),
         flag_reason = case when coalesce(array_length(v_flags, 1), 0) = 0 then null
                            else array_to_string(v_flags, ', ') end
   where id = p_sale;

  perform public.recalc_sales_count(v_sale.seller_id);

  perform public.notify(v_sale.seller_id, 'sale', 'Satış tamamlandı',
    v_title || case when coalesce(array_length(v_flags, 1), 0) = 0
                    then ' satışı onaylandı. Başarılı işlem sayın arttı.'
                    else ' satışı onaylandı fakat incelemeye alındı.' end,
    '/profil');
  perform public.notify(v_sale.buyer_id, 'review', 'Siparişi değerlendir',
    v_title || ' için satıcıyı değerlendir.', '/siparisler');
end; $$;
grant execute on function public.settle_sale(uuid) to authenticated;

create or replace function public.approve_sale(p_sale uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_sale public.sales;
begin
  select * into v_sale from public.sales where id = p_sale;
  if v_sale is null or (v_sale.buyer_id <> auth.uid() and not public.is_staff()) then
    raise exception 'Yetkisiz';
  end if;
  perform public.settle_sale(p_sale);
end; $$;
grant execute on function public.approve_sale(uuid) to authenticated;

create or replace function public.resolve_sales()
returns integer language plpgsql security definer set search_path = public as $$
declare r record; v_count integer := 0;
begin
  for r in select id from public.sales
            where status in ('pending_buyer','confirmed')
              and auto_approve_at < now()
  loop
    perform public.settle_sale(r.id);
    v_count := v_count + 1;
  end loop;
  return v_count;
end; $$;
grant execute on function public.resolve_sales() to authenticated;

create or replace function public.admin_sync_sales_count(p_user uuid)
returns integer language plpgsql security definer set search_path = public as $$
begin
  if public.my_staff_role() is distinct from 'owner' then raise exception 'Yetkisiz'; end if;
  return public.recalc_sales_count(p_user);
end; $$;
grant execute on function public.admin_sync_sales_count(uuid) to authenticated;

-- Sayılmayan (şüpheli) satıştan gelen değerlendirme de incelemeye düşsün
create or replace function public.flag_review_from_sale()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.sale_id is not null and exists (
    select 1 from public.sales s where s.id = new.sale_id and not s.counted
  ) then
    new.status := 'pending';
    new.flag_reason := coalesce(nullif(new.flag_reason, '') || ', ', '') || 'şüpheli işlem';
  end if;
  return new;
end; $$;

drop trigger if exists reviews_flag_sale on public.reviews;
create trigger reviews_flag_sale before insert on public.reviews
for each row execute function public.flag_review_from_sale();

-- Yetkili: işlemi say / saymayı kaldır
create or replace function public.admin_set_sale_counted(p_sale uuid, p_counted boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v_seller uuid;
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;

  update public.sales
     set counted = p_counted,
         flag_reason = case when p_counted then null else coalesce(flag_reason, 'yetkili kararı') end
   where id = p_sale
  returning seller_id into v_seller;

  if v_seller is null then raise exception 'Satış bulunamadı'; end if;
  perform public.recalc_sales_count(v_seller);
end; $$;
grant execute on function public.admin_set_sale_counted(uuid, boolean) to authenticated;

-- ---------- 5w) HESAP SİLME (doğrulamalı) + EKSİK GİRİŞ TEMİZLİĞİ ----------
create table if not exists public.account_cleanup (
  user_id uuid primary key,
  created_at timestamptz not null default now()
);
alter table public.account_cleanup enable row level security;
drop policy if exists account_cleanup_read on public.account_cleanup;
create policy account_cleanup_read on public.account_cleanup for select using (public.is_staff());

-- Hesabı sil: profil + tüm veriler, ardından giriş hesabı.
-- Dönen değer: 'tam' (hepsi silindi) veya 'profil' (giriş kaydı kaldı)
drop function if exists public.admin_delete_account(uuid);

create or replace function public.admin_delete_account(p_user uuid)
returns text language plpgsql security definer set search_path = public, auth as $$
declare v_role text;
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_user = auth.uid() then raise exception 'Kendi hesabını silemezsin'; end if;

  select role into v_role from public.user_roles where user_id = p_user;
  if v_role = 'owner' then raise exception 'Kurucu hesabı silinemez'; end if;
  if v_role = 'moderator' and public.my_staff_role() <> 'owner' then
    raise exception 'Yetkili hesabını sadece kurucu silebilir';
  end if;

  -- Giriş hesabı önce silinirse profil cascade ile gider; olmazsa profili elle sil
  begin
    delete from auth.users where id = p_user;
  exception when others then
    null;
  end;

  delete from public.profiles where id = p_user;

  if exists (select 1 from auth.users where id = p_user) then
    insert into public.account_cleanup (user_id) values (p_user)
    on conflict (user_id) do nothing;
  else
    delete from public.account_cleanup where user_id = p_user;
  end if;

  if exists (select 1 from public.profiles where id = p_user) then
    raise exception 'Hesap silinemedi';
  end if;

  return case when exists (select 1 from auth.users where id = p_user) then 'profil' else 'tam' end;
end; $$;
grant execute on function public.admin_delete_account(uuid) to authenticated;

-- Profili olmayan (silinmiş ama giriş kaydı kalmış) hesapları temizle
create or replace function public.admin_purge_orphan_accounts()
returns integer language plpgsql security definer set search_path = public, auth as $$
declare v_count integer := 0;
begin
  if public.my_staff_role() is distinct from 'owner' then
    raise exception 'Sadece kurucu temizleyebilir';
  end if;

  delete from auth.users u
   where not exists (select 1 from public.profiles p where p.id = u.id)
     and u.id <> auth.uid();

  get diagnostics v_count = row_count;
  delete from public.account_cleanup c
   where not exists (select 1 from auth.users u where u.id = c.user_id);

  return v_count;
end; $$;
grant execute on function public.admin_purge_orphan_accounts() to authenticated;

-- ---------- 5y) KULLANICI KENDİ HESABINI SİLER ----------
-- Şifre kontrolü uygulama tarafında yapılır; burada gerçek silme ve doğrulama var
create or replace function public.delete_my_account()
returns void language plpgsql security definer set search_path = public, auth as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'Giriş yapmalısın'; end if;
  if exists (select 1 from public.user_roles where user_id = v_uid and role = 'owner') then
    raise exception 'Kurucu hesabı silinemez';
  end if;

  begin
    delete from auth.users where id = v_uid;
  exception when others then
    null;
  end;

  delete from public.profiles where id = v_uid;

  if exists (select 1 from public.profiles where id = v_uid) then
    raise exception 'Hesap silinemedi';
  end if;

  if exists (select 1 from auth.users u where u.id = v_uid) then
    insert into public.account_cleanup (user_id) values (v_uid)
    on conflict (user_id) do nothing;
  end if;
end; $$;
grant execute on function public.delete_my_account() to authenticated;

-- ---------- 5z) İLAN SÜRESİ: YENİLE + OTOMATİK SİLME ----------
-- 15 günü dolan ilan gizlenir (expired_at damgalanır).
-- Sahibi 2 gün içinde "Yenile" derse 15 gün daha yayında kalır.
-- Yenilenmeyen ve satışı olmayan ilanlar 2 gün sonunda silinir.
alter table public.listings add column if not exists expired_at timestamptz;

update public.listings
   set expired_at = now() - interval '16 days'
 where status = 'hidden' and expired_at is null and created_at < now() - interval '15 days';

create or replace function public.expire_listings()
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer;
begin
  update public.listings
     set status = 'hidden',
         expired_at = coalesce(expired_at, now())
   where status = 'active'
     and created_at < now() - interval '15 days';
  get diagnostics v_count = row_count;
  return v_count;
end; $$;
grant execute on function public.expire_listings() to anon, authenticated;

create or replace function public.renew_listing(p_listing uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (
    select 1 from public.listings where id = p_listing and seller_id = auth.uid()
  ) then
    raise exception 'Bu ilanın sahibi değilsin';
  end if;
  if public.ban_active(auth.uid()) then
    raise exception 'Hesabınız askıda olduğu için ilan yenilenemez';
  end if;

  update public.listings
     set created_at = now(),
         status = 'active',
         expired_at = null
   where id = p_listing;
end; $$;
grant execute on function public.renew_listing(uuid) to authenticated;

create or replace function public.purge_expired_listings()
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer := 0;
begin
  delete from public.listings l
   where l.expired_at is not null
     and l.expired_at < now() - interval '2 days'
     and not exists (select 1 from public.sales s where s.listing_id = l.id);
  get diagnostics v_count = row_count;
  return v_count;
end; $$;
grant execute on function public.purge_expired_listings() to authenticated;

-- ---------- 5aa) GÖRÜNTÜLENME + YENİLEME SINIRI + ÖNE ÇIKARMA LİMİTİ ----------
-- Bir kişi bir ilana ömrü boyunca 1 görüntülenme verir.
create table if not exists public.listing_views (
  listing_id uuid not null references public.listings (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (listing_id, user_id)
);
alter table public.listing_views enable row level security;

create or replace function public.register_listing_view(p_listing uuid)
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_owner uuid;
  v_count integer;
  v_new boolean := false;
begin
  select seller_id, coalesce(view_count, 0) into v_owner, v_count
    from public.listings where id = p_listing;
  if v_owner is null then return 0; end if;

  -- Kendi ilanına bakan sayılmaz
  if v_uid is not null and v_uid = v_owner then
    return v_count;
  end if;

  if v_uid is null then
    update public.listings set view_count = coalesce(view_count, 0) + 1
     where id = p_listing
    returning view_count into v_count;
    return coalesce(v_count, 0);
  end if;

  insert into public.listing_views (listing_id, user_id)
  values (p_listing, v_uid)
  on conflict (listing_id, user_id) do nothing;
  v_new := found;

  if v_new then
    update public.listings set view_count = coalesce(view_count, 0) + 1
     where id = p_listing
    returning view_count into v_count;
  end if;

  return coalesce(v_count, 0);
end; $$;
grant execute on function public.register_listing_view(uuid) to anon, authenticated;

-- Yenileme: yalnızca son 1 gün kaldığında veya süresi dolduğunda
create or replace function public.renew_listing(p_listing uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_created timestamptz;
begin
  select created_at into v_created
    from public.listings where id = p_listing and seller_id = auth.uid();

  if v_created is null then
    raise exception 'Bu ilanın sahibi değilsin';
  end if;
  if public.ban_active(auth.uid()) then
    raise exception 'Hesabın askıda olduğu için ilan yenilenemez';
  end if;
  if v_created > now() - interval '14 days' then
    raise exception 'İlanın süresi dolmadan yenileyemezsin. Son 1 gün kaldığında yenileyebilirsin.';
  end if;

  update public.listings
     set created_at = now(),
         status = 'active',
         expired_at = null,
         featured_requested = false
   where id = p_listing;
end; $$;
grant execute on function public.renew_listing(uuid) to authenticated;

-- Öne çıkarma talebi: ilan başına sınır + talepler arası bekleme
create or replace function public.request_featured(p_listing uuid, p_days integer default 7)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_owner uuid;
  v_role text;
  v_tier text;
  v_max integer := 2;
  v_cooldown interval := interval '24 hours';
  v_used integer;
  v_pending boolean;
  v_last timestamptz;
  v_left interval;
begin
  if v_uid is null then raise exception 'Giriş yapmalısın'; end if;

  select seller_id into v_owner from public.listings where id = p_listing;
  if v_owner is null then raise exception 'İlan bulunamadı'; end if;
  if v_owner <> v_uid then raise exception 'Bu ilanın sahibi değilsin'; end if;
  if public.ban_active(v_uid) then raise exception 'Hesabın askıda olduğu için talep gönderemezsin'; end if;

  v_role := public.my_staff_role();

  select case
    when exists (select 1 from public.user_tags where user_id = v_uid and tag = 'vip') then 'vip'
    when exists (select 1 from public.user_tags where user_id = v_uid and tag = 'premium') then 'premium'
    else 'normal'
  end into v_tier;

  if v_role is not null then
    v_max := 10;
    v_cooldown := interval '0 hours';
  elsif v_tier = 'vip' then
    v_max := 3;
    v_cooldown := interval '18 hours';
  elsif v_tier = 'premium' then
    v_max := 2;
    v_cooldown := interval '20 hours';
  end if;

  select exists (
    select 1 from public.featured_requests
     where listing_id = p_listing and status = 'pending'
  ) into v_pending;
  if v_pending then
    raise exception 'Bu ilan için onay bekleyen bir talebin var';
  end if;

  select count(*) into v_used
    from public.featured_requests where listing_id = p_listing;
  if v_used >= v_max then
    raise exception 'Bu ilan için en fazla % kez öne çıkarma talebi gönderebilirsin', v_max;
  end if;

  select max(created_at) into v_last
    from public.featured_requests where seller_id = v_uid;
  if v_last is not null and now() - v_last < v_cooldown then
    v_left := v_cooldown - (now() - v_last);
    raise exception 'Yeni talep için beklemen gerekiyor. Kalan süre: % saat',
      greatest(1, ceil(extract(epoch from v_left) / 3600)::integer);
  end if;

  insert into public.featured_requests (listing_id, seller_id, days)
  values (p_listing, v_uid, p_days);
end; $$;
grant execute on function public.request_featured(uuid, integer) to authenticated;

-- ---------- 5ab) ÇERÇEVE SEÇİMİ (sunucu doğrulamalı) ----------
-- Başarı çerçeveleri yalnızca hak edildiğinde takılabilir.
create or replace function public.frame_unlocked(p_frame text, p_user uuid default null)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := coalesce(p_user, auth.uid());
  v_rating numeric := 0;
  v_reviews integer := 0;
  v_sales integer := 0;
  v_minutes integer;
  v_days integer := 0;
  v_listings integer := 0;
  v_views integer := 0;
  v_favs integer := 0;
begin
  if v_user is null then return false; end if;

  if exists (select 1 from public.user_frames where user_id = v_user and frame = p_frame) then
    return true;
  end if;

  if p_frame = 'member' then return true; end if;

  if p_frame = 'verified_seller' then
    return exists (select 1 from public.profiles where id = v_user and verified_seller)
        or exists (select 1 from public.user_tags where user_id = v_user and tag = 'verified_seller');
  end if;

  if p_frame in ('vip', 'premium') then
    return exists (select 1 from public.user_tags where user_id = v_user and tag = p_frame);
  end if;

  if p_frame in ('moderator', 'owner') then
    return exists (select 1 from public.user_roles where user_id = v_user and role = p_frame);
  end if;

  select coalesce(rating, 0), coalesce(review_count, 0), coalesce(sales_count, 0),
         greatest(0, extract(day from now() - created_at)::integer)
    into v_rating, v_reviews, v_sales, v_days
    from public.profiles where id = v_user;

  select count(*) filter (where status = 'active'),
         coalesce(sum(view_count), 0),
         coalesce(sum(favorite_count), 0)
    into v_listings, v_views, v_favs
    from public.listings where seller_id = v_user;

  v_minutes := public.seller_response_minutes(v_user);

  return case p_frame
    when 'ach_first_sale' then v_sales >= 1
    when 'ach_member_1y' then v_days >= 30
    when 'ach_sales_10' then v_sales >= 10
    when 'ach_reviews_10' then v_reviews >= 10
    when 'ach_listings_10' then v_listings >= 10
    when 'ach_fast_20' then coalesce(v_minutes, 99999) > 0 and coalesce(v_minutes, 99999) <= 20
    when 'ach_sales_25' then v_sales >= 25
    when 'ach_reviews_30_45' then v_reviews >= 30 and v_rating >= 4.5
    when 'ach_sales_50' then v_sales >= 50
    when 'ach_views_1000' then v_views >= 1000
    when 'ach_fast_5' then coalesce(v_minutes, 99999) > 0 and coalesce(v_minutes, 99999) <= 5
    when 'ach_favorites_100' then v_favs >= 100
    when 'ach_rating_50' then v_reviews >= 20 and v_rating >= 4.95
    when 'ach_sales_100' then v_sales >= 100
    when 'ach_reviews_100' then v_reviews >= 100
    else false
  end;
end; $$;
grant execute on function public.frame_unlocked(text, uuid) to anon, authenticated;

create or replace function public.set_frame(p_frame text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısın'; end if;
  if not public.frame_unlocked(p_frame) then
    raise exception 'Bu çerçeve henüz açılmadı';
  end if;
  update public.profiles set equipped_frame = p_frame where id = auth.uid();
end; $$;
grant execute on function public.set_frame(text) to authenticated;

-- ---------- 5ac) ÇERÇEVE KURALLARI (güncel) ----------
create or replace function public.frame_unlocked(p_frame text, p_user uuid default null)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_user uuid := coalesce(p_user, auth.uid());
  v_rating numeric := 0;
  v_reviews integer := 0;
  v_sales integer := 0;
  v_minutes integer;
  v_days integer := 0;
  v_listings integer := 0;
  v_views integer := 0;
  v_favs integer := 0;
begin
  if v_user is null then return false; end if;

  if exists (select 1 from public.user_frames where user_id = v_user and frame = p_frame) then
    return true;
  end if;

  if p_frame = 'member' then return true; end if;

  if p_frame = 'verified_seller' then
    return exists (select 1 from public.profiles where id = v_user and verified_seller)
        or exists (select 1 from public.user_tags where user_id = v_user and tag = 'verified_seller');
  end if;

  if p_frame in ('vip', 'premium') then
    return exists (select 1 from public.user_tags where user_id = v_user and tag = p_frame);
  end if;

  if p_frame in ('moderator', 'owner') then
    return exists (select 1 from public.user_roles where user_id = v_user and role = p_frame);
  end if;

  select coalesce(rating, 0), coalesce(review_count, 0), coalesce(sales_count, 0),
         greatest(0, extract(day from now() - created_at)::integer)
    into v_rating, v_reviews, v_sales, v_days
    from public.profiles where id = v_user;

  select count(*) filter (where status = 'active'),
         coalesce(sum(view_count), 0),
         coalesce(sum(favorite_count), 0)
    into v_listings, v_views, v_favs
    from public.listings where seller_id = v_user;

  v_minutes := public.seller_response_minutes(v_user);

  return case p_frame
    when 'ach_first_sale' then v_sales >= 1
    when 'ach_member_1y' then v_days >= 30
    when 'ach_sales_10' then v_sales >= 10
    when 'ach_rating_40' then v_reviews >= 10 and v_rating >= 4.0
    when 'ach_listings_10' then v_listings >= 10
    when 'ach_fast_20' then coalesce(v_minutes, 99999) > 0 and coalesce(v_minutes, 99999) <= 20
    when 'ach_sales_25' then v_sales >= 25
    when 'ach_rating_45' then v_reviews >= 30 and v_rating >= 4.5
    when 'ach_sales_50' then v_sales >= 50
    when 'ach_views_1000' then v_views >= 1000
    when 'ach_fast_5' then coalesce(v_minutes, 99999) > 0 and coalesce(v_minutes, 99999) <= 5
    when 'ach_favorites_100' then v_favs >= 100
    when 'ach_rating_48' then v_reviews >= 60 and v_rating >= 4.8
    when 'ach_rating_50' then v_reviews >= 20 and v_rating >= 4.95
    when 'ach_sales_100' then v_sales >= 100
    when 'ach_rating_100' then v_reviews >= 100 and v_rating >= 4.5
    else false
  end;
end; $$;
grant execute on function public.frame_unlocked(text, uuid) to anon, authenticated;

-- Çerçeve verme/alma yalnızca kurucuda
create or replace function public.admin_set_frame(
  p_user uuid,
  p_frame text,
  p_remove boolean default false
) returns void language plpgsql security definer set search_path = public as $$
begin
  if public.my_staff_role() is distinct from 'owner' then
    raise exception 'Çerçeve verme/alma yalnızca kurucuya açık';
  end if;

  if p_frame not in (
    'member','verified_seller','vip','premium','moderator','owner',
    'ach_first_sale','ach_member_1y','ach_sales_10','ach_rating_40','ach_listings_10',
    'ach_fast_20','ach_sales_25','ach_rating_45','ach_sales_50','ach_views_1000',
    'ach_fast_5','ach_favorites_100','ach_rating_48','ach_rating_50','ach_sales_100',
    'ach_rating_100'
  ) then
    raise exception 'Geçersiz çerçeve';
  end if;

  if p_remove then
    delete from public.user_frames where user_id = p_user and frame = p_frame;
    update public.profiles set equipped_frame = 'member'
     where id = p_user and equipped_frame = p_frame;
  else
    insert into public.user_frames (user_id, frame, granted_by)
    values (p_user, p_frame, auth.uid())
    on conflict (user_id, frame) do nothing;
  end if;
end; $$;
grant execute on function public.admin_set_frame(uuid, text, boolean) to authenticated;






-- Satış sayılırken ek sinyal: son 30 günde yeni hesaplardan gelen işlemler
create or replace function public.settle_sale(p_sale uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_sale public.sales;
  v_age interval;
  v_pair integer;
  v_day integer;
  v_fresh integer;
  v_flags text[] := '{}';
  v_title text;
begin
  select * into v_sale from public.sales where id = p_sale;
  if v_sale is null then raise exception 'Satış bulunamadı'; end if;
  if v_sale.status = 'approved' then return; end if;

  select now() - created_at into v_age from public.profiles where id = v_sale.buyer_id;

  select count(*) into v_pair from public.sales
   where seller_id = v_sale.seller_id and buyer_id = v_sale.buyer_id
     and status = 'approved' and counted
     and created_at > now() - interval '30 days';

  select count(*) into v_day from public.sales
   where seller_id = v_sale.seller_id and status = 'approved' and counted
     and coalesce(approved_at, created_at) > now() - interval '1 day';

  -- Alıcı hesabı satış anında 30 günden genç olan sayılan işlemler
  select count(*) into v_fresh
    from public.sales s
    join public.profiles p on p.id = s.buyer_id
   where s.seller_id = v_sale.seller_id
     and s.status = 'approved' and s.counted
     and s.created_at > now() - interval '30 days'
     and p.created_at > s.created_at - interval '30 days';

  if v_age is not null and v_age < interval '7 days' then
    v_flags := array_append(v_flags, 'alıcı hesabı yeni');
  end if;
  if v_pair >= 2 then
    v_flags := array_append(v_flags, 'aynı çift çok işlem');
  end if;
  if v_day >= 8 then
    v_flags := array_append(v_flags, 'günlük satış sınırı');
  end if;
  if v_fresh >= 3 then
    v_flags := array_append(v_flags, 'yeni hesaplardan işlem');
  end if;

  select title into v_title from public.listings where id = v_sale.listing_id;

  update public.sales
     set status = 'approved',
         approved_at = now(),
         counted = (coalesce(array_length(v_flags, 1), 0) = 0),
         flag_reason = case when coalesce(array_length(v_flags, 1), 0) = 0 then null
                            else array_to_string(v_flags, ', ') end
   where id = p_sale;

  perform public.recalc_sales_count(v_sale.seller_id);

  perform public.notify(v_sale.seller_id, 'sale', 'Satış tamamlandı',
    v_title || case when coalesce(array_length(v_flags, 1), 0) = 0
                    then ' satışı onaylandı. Başarılı işlem sayın arttı.'
                    else ' satışı onaylandı fakat incelemeye alındı.' end,
    '/profil');
  perform public.notify(v_sale.buyer_id, 'review', 'Siparişi değerlendir',
    v_title || ' için satıcıyı değerlendir.', '/siparisler');
end; $$;
grant execute on function public.settle_sale(uuid) to authenticated;

-- ---------- 5x) ASKIYA ALMA (SÜRELİ / KALICI) + ARD ARDA YENİ HESAP KURALI ----------
alter table public.profiles add column if not exists banned_until timestamptz;
alter table public.profiles add column if not exists ban_reason text;
update public.profiles set banned_until = null where banned is false;

-- Askı gerçekten etkin mi? (süresi dolmuşsa etkin değil)
create or replace function public.ban_active(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select p.banned and (p.banned_until is null or p.banned_until > now())
      from public.profiles p where p.id = p_user
  ), false);
$$;
grant execute on function public.ban_active(uuid) to anon, authenticated;

-- Süresi dolan askıları temizle
create or replace function public.expire_bans()
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer := 0;
begin
  update public.profiles
     set banned = false, banned_until = null, ban_reason = null
   where banned and banned_until is not null and banned_until <= now();
  get diagnostics v_count = row_count;
  return v_count;
end; $$;
grant execute on function public.expire_bans() to authenticated;

-- Askıya al: p_days null/0 ise kalıcı, değilse günlük
drop function if exists public.admin_set_banned(uuid, boolean);

create or replace function public.admin_set_banned(
  p_user uuid,
  p_banned boolean,
  p_days integer default null,
  p_reason text default null
) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_user = auth.uid() then raise exception 'Kendini askıya alamazsın'; end if;
  if (select role from public.user_roles where user_id = p_user) = 'owner' then
    raise exception 'Kurucu askıya alınamaz';
  end if;

  if p_banned then
    update public.profiles
       set banned = true,
           banned_until = case
             when p_days is null or p_days <= 0 then null
             else now() + make_interval(days => least(greatest(p_days, 1), 3650))
           end,
           ban_reason = p_reason
     where id = p_user;

    update public.listings set status = 'hidden'
     where seller_id = p_user and status = 'active';
  else
    update public.profiles
       set banned = false, banned_until = null, ban_reason = null
     where id = p_user;
  end if;
end; $$;
grant execute on function public.admin_set_banned(uuid, boolean, integer, text) to authenticated;

-- Askıdaki kullanıcı ilan açamaz (süreli askı bitince otomatik açılır)
create or replace function public.block_banned_listing()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.ban_active(new.seller_id) then
    raise exception 'Hesabınız askıya alındığı için ilan oluşturamazsınız';
  end if;
  return new;
end; $$;

-- --- Değerlendirme kontrolü: ard arda yeni hesaplardan gelen 3 puan incelemeye düşer ---
create or replace function public.guard_review()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_age interval;
  v_pair integer;
  v_day integer;
  v_counted boolean;
  v_young_streak integer := 0;
  v_flags text[] := '{}';
begin
  if new.sale_id is null then
    raise exception 'Değerlendirme için onaylanmış satış gerekir';
  end if;

  select s.counted into v_counted
    from public.sales s
   where s.id = new.sale_id
     and s.seller_id = new.seller_id
     and s.buyer_id = new.buyer_id
     and s.status = 'approved';

  if not found then
    raise exception 'Sadece onaylanmış satıştan sonra değerlendirme yapılabilir';
  end if;
  if v_counted is false then
    v_flags := array_append(v_flags, 'şüpheli işlem');
  end if;

  select now() - created_at into v_age from public.profiles where id = new.buyer_id;
  if v_age is null then raise exception 'Alıcı bulunamadı'; end if;
  if v_age < interval '2 days' then
    raise exception 'Hesabın 2 günlük olduktan sonra değerlendirme yapabilirsin';
  end if;

  select count(*) into v_pair from public.reviews
   where buyer_id = new.buyer_id and seller_id = new.seller_id
     and created_at > now() - interval '30 days';
  if v_pair > 0 then
    raise exception 'Aynı satıcıyı 30 günde yalnızca bir kez değerlendirebilirsin';
  end if;

  select count(*) into v_day from public.reviews
   where buyer_id = new.buyer_id and created_at > now() - interval '1 day';
  if v_day >= 5 then
    raise exception 'Günde en fazla 5 değerlendirme yapabilirsin';
  end if;

  -- Satıcının son 3 onaylı puanı da 30 günden genç hesaplardan mı?
  select count(*) into v_young_streak from (
    select (p.created_at > r.created_at - interval '30 days') as young
      from public.reviews r
      join public.profiles p on p.id = r.buyer_id
     where r.seller_id = new.seller_id and r.status = 'approved'
     order by r.created_at desc
     limit 3
  ) t where t.young;

  if v_age < interval '30 days' then
    v_flags := array_append(v_flags, 'yeni hesap');
  end if;
  if exists (
    select 1 from public.reviews r
     where r.buyer_id = new.seller_id and r.seller_id = new.buyer_id
       and r.created_at > now() - interval '30 days'
  ) then
    v_flags := array_append(v_flags, 'karşılıklı değerlendirme');
  end if;
  if (select count(*) from public.reviews r
       where r.buyer_id = new.buyer_id and r.created_at > now() - interval '30 days') >= 6 then
    v_flags := array_append(v_flags, 'çok sık değerlendirme');
  end if;
  if v_young_streak >= 3 then
    v_flags := array_append(v_flags, 'ard arda yeni hesaplardan puan');
  end if;

  if array_length(v_flags, 1) > 0 then
    new.status := 'pending';
    new.flag_reason := array_to_string(v_flags, ', ');
  end if;

  return new;
end; $$;

-- --- Satış kontrolü: ard arda 3 yeni hesap işlemi incelemeye düşer ---
create or replace function public.settle_sale(p_sale uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_sale public.sales;
  v_age interval;
  v_pair integer;
  v_day integer;
  v_young_streak integer := 0;
  v_flags text[] := '{}';
  v_title text;
begin
  select * into v_sale from public.sales where id = p_sale;
  if v_sale is null then raise exception 'Satış bulunamadı'; end if;
  if v_sale.status = 'approved' then return; end if;

  select now() - created_at into v_age from public.profiles where id = v_sale.buyer_id;

  select count(*) into v_pair from public.sales
   where seller_id = v_sale.seller_id and buyer_id = v_sale.buyer_id
     and status = 'approved' and counted
     and created_at > now() - interval '30 days';

  select count(*) into v_day from public.sales
   where seller_id = v_sale.seller_id and status = 'approved' and counted
     and coalesce(approved_at, created_at) > now() - interval '1 day';

  -- Satıcının son 3 sayılan işlemi de 30 günden genç hesaplardan mı?
  select count(*) into v_young_streak from (
    select (p.created_at > s.created_at - interval '30 days') as young
      from public.sales s
      join public.profiles p on p.id = s.buyer_id
     where s.seller_id = v_sale.seller_id and s.status = 'approved' and s.counted
     order by s.created_at desc
     limit 3
  ) t where t.young;

  if v_age is not null and v_age < interval '7 days' then
    v_flags := array_append(v_flags, 'alıcı hesabı yeni');
  end if;
  if v_pair >= 2 then
    v_flags := array_append(v_flags, 'aynı çift çok işlem');
  end if;
  if v_day >= 8 then
    v_flags := array_append(v_flags, 'günlük satış sınırı');
  end if;
  if v_young_streak >= 3 then
    v_flags := array_append(v_flags, 'ard arda yeni hesap işlemi');
  end if;

  select title into v_title from public.listings where id = v_sale.listing_id;

  update public.sales
     set status = 'approved',
         approved_at = now(),
         counted = (coalesce(array_length(v_flags, 1), 0) = 0),
         flag_reason = case when coalesce(array_length(v_flags, 1), 0) = 0 then null
                            else array_to_string(v_flags, ', ') end
   where id = p_sale;

  perform public.recalc_sales_count(v_sale.seller_id);

  perform public.notify(v_sale.seller_id, 'sale', 'Satış tamamlandı',
    v_title || case when coalesce(array_length(v_flags, 1), 0) = 0
                    then ' satışı onaylandı. Başarılı işlem sayın arttı.'
                    else ' satışı onaylandı fakat incelemeye alındı.' end,
    '/profil');
  perform public.notify(v_sale.buyer_id, 'review', 'Siparişi değerlendir',
    v_title || ' için satıcıyı değerlendir.', '/siparisler');
end; $$;
grant execute on function public.settle_sale(uuid) to authenticated;

-- ============================================================
--  SON KONTROL — hepsi "var" görünmeli
-- ============================================================
notify pgrst, 'reload schema';

select 'tablo: ' || tablename as kontrol, 'var' as durum
from pg_tables
where schemaname = 'public'
  and tablename in ('profiles','listings','user_roles','user_tags','user_frames','notifications',
                    'conversations','conversation_state','messages','sales','reviews',
                    'support_tickets','seller_applications','featured_requests','reports',
                    'announcements','user_blocks','listing_favorites','user_notes','listing_discounts')
union all
select 'fonksiyon: ' || proname, 'var'
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('my_staff_role','is_staff','email_for_username','notify','mark_sold',
                  'buyer_confirm','approve_sale','resolve_sales','admin_set_tag','admin_set_role',
                  'admin_set_frame','admin_set_banned','admin_delete_account','admin_feature_listing',
                  'admin_set_listing_status','admin_remove_role','expire_listings','renew_listing',
                  'admin_notify','is_blocked_between','reply_review','admin_delete_review',
                  'admin_clear_reviews','admin_set_sales_count','admin_sync_sales_count','send_message',
                  'admin_clear_conversation','after_review_delete','increment_listing_view',
                  'toggle_listing_favorite','seller_response_minutes','my_discount_limit',
                  'my_discount_usage','apply_listing_discount','cancel_listing_discount',
                  'recalc_seller_rating','admin_set_review_status','settle_sale',
                  'recalc_sales_count','admin_set_sale_counted','admin_purge_orphan_accounts','ban_active','expire_bans')
union all
select 'depo: ' || id, 'var' from storage.buckets where id in ('avatars','listing-images')
order by 1;


-- ---------- 5af) YETKİLİ VİTRİNİ ----------
-- Kurucu her hafta en fazla 3 ilan seçer. Seçim yoksa vitrin hiç görünmez.
create table if not exists public.staff_showcase (
  week_start date not null,
  position smallint not null check (position between 1 and 3),
  listing_id uuid not null references public.listings (id) on delete cascade,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (week_start, position)
);

alter table public.staff_showcase enable row level security;

drop policy if exists "staff showcase read" on public.staff_showcase;
create policy "staff showcase read" on public.staff_showcase for select using (true);

grant select on public.staff_showcase to anon, authenticated;

-- Seçimi kaydet (boş dizi = vitrini bu hafta kapat)
create or replace function public.admin_set_showcase(p_listing_ids uuid[])
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_week date := date_trunc('week', now())::date;
  v_count integer := 0;
begin
  if public.my_staff_role() is distinct from 'owner' then
    raise exception 'Yetkili vitrinini sadece kurucu seçebilir';
  end if;

  delete from public.staff_showcase where week_start = v_week;

  if p_listing_ids is null or array_length(p_listing_ids, 1) is null then
    return 0;
  end if;

  insert into public.staff_showcase (week_start, position, listing_id, created_by)
  select v_week, row_number() over (), s.id, auth.uid()
    from (select unnest(p_listing_ids[1:3]) as id) s
   where exists (
     select 1 from public.listings l where l.id = s.id and l.status = 'active'
   );

  select count(*) into v_count from public.staff_showcase where week_start = v_week;
  return v_count;
end; $$;
grant execute on function public.admin_set_showcase(uuid[]) to authenticated;

-- 60 günden eski seçimleri temizle
delete from public.staff_showcase where week_start < (now()::date - 60);


-- ---------- 5ag) GOOGLE İLE KAYIT ----------
-- Google'dan gelen isim ve fotoğraf profile yazılır.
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

  return new;
end; $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();


-- ---------- 5ah) ASKIYA ALMA (SAĞLAM SÜRÜM) ----------
-- Kolonlar
alter table public.profiles add column if not exists banned boolean not null default false;
alter table public.profiles add column if not exists banned_until timestamptz;
alter table public.profiles add column if not exists ban_reason text;

-- Askı gerçekten etkin mi?
create or replace function public.ban_active(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select p.banned and (p.banned_until is null or p.banned_until > now())
      from public.profiles p where p.id = p_user
  ), false);
$$;
grant execute on function public.ban_active(uuid) to anon, authenticated;

-- Süresi dolanları temizle
create or replace function public.expire_bans()
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer := 0;
begin
  update public.profiles
     set banned = false, banned_until = null, ban_reason = null
   where banned and banned_until is not null and banned_until <= now();
  get diagnostics v_count = row_count;
  return v_count;
end; $$;
grant execute on function public.expire_bans() to authenticated;

-- Eski imzaları temizle (parametre karmaşasını önler)
drop function if exists public.admin_set_banned(uuid, boolean);
drop function if exists public.admin_set_banned(uuid, boolean, integer);

create or replace function public.admin_set_banned(
  p_user uuid,
  p_banned boolean,
  p_days integer default null,
  p_reason text default null
) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_user = auth.uid() then raise exception 'Kendini askıya alamazsın'; end if;
  if (select role from public.user_roles where user_id = p_user) = 'owner' then
    raise exception 'Kurucu askıya alınamaz';
  end if;
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'Kullanıcı bulunamadı';
  end if;

  if p_banned then
    update public.profiles
       set banned = true,
           banned_until = case
             when p_days is null or p_days <= 0 then null
             else now() + make_interval(days => least(greatest(p_days, 1), 3650))
           end,
           ban_reason = nullif(trim(coalesce(p_reason, '')), '')
     where id = p_user;

    update public.listings set status = 'hidden'
     where seller_id = p_user and status = 'active';
  else
    update public.profiles
       set banned = false, banned_until = null, ban_reason = null
     where id = p_user;
  end if;
end; $$;
grant execute on function public.admin_set_banned(uuid, boolean, integer, text) to authenticated;

-- Yetkilinin profili doğrudan güncelleyebilmesi (fonksiyon yoksa yedek yol)
drop policy if exists "Yetkili profilleri günceller" on public.profiles;
create policy "Yetkili profilleri günceller" on public.profiles for update
  using (public.is_staff()) with check (public.is_staff());

-- Askıdaki kullanıcı ilan ve mesaj gönderemez (veritabanı seviyesinde)
create or replace function public.guard_banned_listing()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.ban_active(new.seller_id) then
    raise exception 'Hesabın askıda olduğu için ilan ekleyemezsin';
  end if;
  return new;
end; $$;

drop trigger if exists listings_ban_guard on public.listings;
create trigger listings_ban_guard before insert on public.listings
for each row execute function public.guard_banned_listing();

create or replace function public.guard_banned_message()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.ban_active(new.sender_id) then
    raise exception 'Hesabın askıda olduğu için mesaj gönderemezsin';
  end if;
  return new;
end; $$;

drop trigger if exists messages_ban_guard on public.messages;
create trigger messages_ban_guard before insert on public.messages
for each row execute function public.guard_banned_message();


-- ---------- 5ai) ASKIYA ALAN YETKİLİ + TAM ERİŞİM ENGELİ ----------
alter table public.profiles add column if not exists banned_by uuid references public.profiles (id) on delete set null;

create or replace function public.admin_set_banned(
  p_user uuid,
  p_banned boolean,
  p_days integer default null,
  p_reason text default null
) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;
  if p_user = auth.uid() then raise exception 'Kendini askıya alamazsın'; end if;
  if (select role from public.user_roles where user_id = p_user) = 'owner' then
    raise exception 'Kurucu askıya alınamaz';
  end if;
  if not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'Kullanıcı bulunamadı';
  end if;

  if p_banned then
    update public.profiles
       set banned = true,
           banned_until = case
             when p_days is null or p_days <= 0 then null
             else now() + make_interval(days => least(greatest(p_days, 1), 3650))
           end,
           ban_reason = nullif(trim(coalesce(p_reason, '')), ''),
           banned_by = auth.uid()
     where id = p_user;

    update public.listings set status = 'hidden'
     where seller_id = p_user and status = 'active';
  else
    update public.profiles
       set banned = false, banned_until = null, ban_reason = null, banned_by = null
     where id = p_user;
  end if;
end; $$;
grant execute on function public.admin_set_banned(uuid, boolean, integer, text) to authenticated;

-- Süresi dolan askıda "kim askıya aldı" bilgisi de temizlenir
create or replace function public.expire_bans()
returns integer language plpgsql security definer set search_path = public as $$
declare v_count integer := 0;
begin
  update public.profiles
     set banned = false, banned_until = null, ban_reason = null, banned_by = null
   where banned and banned_until is not null and banned_until <= now();
  get diagnostics v_count = row_count;
  return v_count;
end; $$;
grant execute on function public.expire_bans() to authenticated;

-- Askıdaki hesap ilanları ve mesajları OKUYAMAZ (sunucu tarafı)
drop policy if exists "Askıdaki hesap ilan göremez" on public.listings;
create policy "Askıdaki hesap ilan göremez" on public.listings as restrictive for select
  using (not public.ban_active(auth.uid()));

drop policy if exists "Askıdaki hesap sohbet göremez" on public.messages;
create policy "Askıdaki hesap sohbet göremez" on public.messages as restrictive for select
  using (not public.ban_active(auth.uid()));

drop policy if exists "Askıdaki hesap konuşma göremez" on public.conversations;
create policy "Askıdaki hesap konuşma göremez" on public.conversations as restrictive for select
  using (not public.ban_active(auth.uid()));

notify pgrst, 'reload schema';

-- ---------- 5aj) GOOGLE İLE KAYIT OLANLARIN PROFİLİ ----------
-- Google'dan gelen isim ve fotoğraf profile yazılır.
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

  return new;
end; $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

-- Giriş yapan kullanıcı kendi profili yoksa oluştur (Google dahil her yol için güvence)
create or replace function public.ensure_my_profile()
returns boolean language plpgsql security definer set search_path = public, auth as $$
declare
  v_uid uuid := auth.uid();
  v_base text;
  v_username text;
  v_avatar text;
  v_email text;
begin
  if v_uid is null then return false; end if;
  if exists (select 1 from public.profiles where id = v_uid) then return true; end if;

  select u.email, u.raw_user_meta_data into v_email, v_base
    from auth.users u where u.id = v_uid;

  v_avatar := coalesce(
    nullif(v_base ->> 'avatar_url', ''),
    nullif(v_base ->> 'picture', '')
  );

  v_base := coalesce(
    nullif(v_base ->> 'username', ''),
    nullif(v_base ->> 'display_name', ''),
    nullif(v_base ->> 'full_name', ''),
    nullif(v_base ->> 'name', ''),
    nullif(split_part(coalesce(v_email, ''), '@', 1), ''),
    'oyuncu'
  );

  v_username := lower(v_base);
  v_username := regexp_replace(v_username, '\s+', '_', 'g');
  v_username := regexp_replace(v_username, '[^a-z0-9_.]', '', 'g');

  if length(v_username) < 3 then
    v_username := v_username || '_' || substr(v_uid::text, 1, 4);
  end if;

  begin
    insert into public.profiles (id, username, email, avatar_url)
    values (v_uid, v_username, v_email, v_avatar)
    on conflict (id) do nothing;
  exception when unique_violation then
    insert into public.profiles (id, username, email, avatar_url)
    values (v_uid, left(v_username, 18) || '_' || substr(v_uid::text, 1, 6), v_email, v_avatar)
    on conflict (id) do nothing;
  end;

  return true;
end; $$;
grant execute on function public.ensure_my_profile() to authenticated;

-- Panel: profili olmayan (önce Google ile açılmış) hesapları listeye ekle
create or replace function public.admin_repair_profiles()
returns integer language plpgsql security definer set search_path = public, auth as $$
declare
  r record;
  v_base text;
  v_username text;
  v_avatar text;
  v_count integer := 0;
begin
  if not public.is_staff() then raise exception 'Yetkisiz'; end if;

  for r in
    select u.id, u.email, u.raw_user_meta_data
      from auth.users u
     where not exists (select 1 from public.profiles p where p.id = u.id)
  loop
    v_base := coalesce(
      nullif(r.raw_user_meta_data ->> 'username', ''),
      nullif(r.raw_user_meta_data ->> 'display_name', ''),
      nullif(r.raw_user_meta_data ->> 'full_name', ''),
      nullif(r.raw_user_meta_data ->> 'name', ''),
      nullif(split_part(coalesce(r.email, ''), '@', 1), ''),
      'oyuncu'
    );

    v_username := lower(v_base);
    v_username := regexp_replace(v_username, '\s+', '_', 'g');
    v_username := regexp_replace(v_username, '[^a-z0-9_.]', '', 'g');

    if length(v_username) < 3 then
      v_username := v_username || '_' || substr(r.id::text, 1, 4);
    end if;

    v_avatar := coalesce(
      nullif(r.raw_user_meta_data ->> 'avatar_url', ''),
      nullif(r.raw_user_meta_data ->> 'picture', '')
    );

    begin
      insert into public.profiles (id, username, email, avatar_url)
      values (r.id, v_username, r.email, v_avatar)
      on conflict (id) do nothing;
      v_count := v_count + 1;
    exception when unique_violation then
      insert into public.profiles (id, username, email, avatar_url)
      values (r.id, left(v_username, 18) || '_' || substr(r.id::text, 1, 6), r.email, v_avatar)
      on conflict (id) do nothing;
      v_count := v_count + 1;
    end;
  end loop;

  return v_count;
end; $$;
grant execute on function public.admin_repair_profiles() to authenticated;

notify pgrst, 'reload schema';

-- ---------- 5ak) LUMI BOT ----------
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

-- ---------- 5am) LUMI BOT GÜNCELLEME 3 ----------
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

-- ---------- 5an) LUMI BOT GÜNCELLEME 4 ----------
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
