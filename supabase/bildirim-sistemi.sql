-- =====================================================================
--  CPMSatis — Bildirim sistemi (üst bildirim + uygulama bildirimi)
--  - Üst bildirim: site üstünde şerit + tarayıcı bildirimi (herkese)
--  - Uygulama bildirimi: kişiye veya herkese; her zaman üst bildirim de çıkar
--  Supabase > SQL Editor > yapıştır > RUN
-- =====================================================================

create table if not exists public.app_broadcasts (
  id uuid primary key default gen_random_uuid(),
  kind text not null default 'top',      -- 'top' | 'app'
  title text not null,
  body text,
  image_url text,
  created_by uuid,
  created_at timestamptz not null default now()
);
alter table public.app_broadcasts enable row level security;

drop policy if exists "app_broadcasts herkese acik" on public.app_broadcasts;
create policy "app_broadcasts herkese acik" on public.app_broadcasts
  for select using (true);

-- realtime (canlı şerit için)
do $$
begin
  begin
    alter publication supabase_realtime add table public.app_broadcasts;
  exception when others then null;
  end;
end $$;

-- ---------- 1) Üst bildirim (yalnızca herkese) ----------
create or replace function public.broadcast_send(
  p_title text,
  p_body text default null,
  p_image text default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
begin
  if not public.is_staff() then
    raise exception 'Bu işlem yetkili gerektirir';
  end if;
  if coalesce(btrim(p_title), '') = '' then
    raise exception 'Başlık boş olamaz';
  end if;

  insert into public.app_broadcasts (kind, title, body, image_url, created_by)
  values (
    'top',
    left(btrim(p_title), 120),
    nullif(left(btrim(coalesce(p_body, '')), 500), ''),
    nullif(btrim(coalesce(p_image, '')), ''),
    auth.uid()
  )
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id);
end; $$;
grant execute on function public.broadcast_send(text, text, text) to authenticated;

-- ---------- 2) Uygulama bildirimi (kişiye veya herkese) ----------
create or replace function public.broadcast_app_send(
  p_title text,
  p_body text default null,
  p_image text default null,
  p_target text default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_target uuid;
  v_title text := left(btrim(coalesce(p_title, '')), 120);
  v_body text := nullif(left(btrim(coalesce(p_body, '')), 500), '');
  v_image text := nullif(btrim(coalesce(p_image, '')), '');
  v_count integer := 0;
begin
  if not public.is_staff() then
    raise exception 'Bu işlem yetkili gerektirir';
  end if;
  if v_title = '' then
    raise exception 'Başlık boş olamaz';
  end if;

  if btrim(coalesce(p_target, '')) <> '' then
    select p.id into v_target
      from public.profiles p
      left join auth.users u on u.id = p.id
     where lower(p.username) = lower(btrim(p_target))
        or lower(coalesce(u.email, '')) = lower(btrim(p_target))
     limit 1;

    if v_target is null then
      raise exception 'Kullanıcı bulunamadı: %', p_target;
    end if;
  end if;

  if v_target is null then
    insert into public.notifications (user_id, kind, title, body, link)
    select p.id, 'app', v_title, v_body, null
      from public.profiles p
     where coalesce(p.is_bot, false) = false
       and coalesce(p.banned, false) = false;
    get diagnostics v_count = row_count;
  else
    insert into public.notifications (user_id, kind, title, body, link)
    values (v_target, 'app', v_title, v_body, null);
    v_count := 1;
  end if;

  -- uygulama bildirimi her zaman üst bildirim olarak da çıkar
  insert into public.app_broadcasts (kind, title, body, image_url, created_by)
  values ('app', v_title, v_body, v_image, auth.uid());

  return jsonb_build_object('ok', true, 'sent', v_count, 'everyone', v_target is null);
end; $$;
grant execute on function public.broadcast_app_send(text, text, text, text) to authenticated;

notify pgrst, 'reload schema';
