-- =====================================================================
--  LUMI BOT — kurulum (tek dosya, tekrar çalıştırılabilir)
--  Supabase > SQL Editor içine yapıştırıp bir kez çalıştır.
-- =====================================================================

-- ---------- 1) Alanlar ----------
alter table public.profiles add column if not exists is_bot boolean not null default false;
alter table public.messages add column if not exists kind text not null default 'text';
alter table public.messages add column if not exists meta jsonb;

-- ---------- 2) Bot hesabı ----------
do $$
declare
  v_bot uuid := '00000000-0000-4000-8000-00000000b07b';
begin
  begin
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
  exception when unique_violation then null;
  end;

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
    username = 'lumibot',
    email = null,
    avatar_url = '/Cpmsatis/lumi-bot.png',
    bio = excluded.bio,
    is_bot = true,
    staff_tag = 'bot';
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
