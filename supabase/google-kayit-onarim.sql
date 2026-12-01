-- Google ile kayıt olanlar panelde görünsün
-- Supabase > SQL Editor içine yapıştırıp bir kez çalıştır.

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
