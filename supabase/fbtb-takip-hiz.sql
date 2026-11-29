-- =====================================================================
--  FBTB: "canceling statement due to statement timeout" (takip ettir)
--  Sebep: follows tablosunda index yoktu; 60.000 üye için her satırda
--  tam tablo taraması yapılıyordu.
--  - Index'ler eklendi
--  - Fonksiyon zaman dilimli çalışır (20 sn), kalanı menü devam ettirir
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar edilebilir).
-- =====================================================================

create index if not exists follows_follower_following_idx
  on public.follows (follower_id, following_id);

create index if not exists follows_following_idx
  on public.follows (following_id);

create index if not exists fbtb_members_created_at_idx
  on public.fbtb_members (created_at);

-- ---------- Takip ettir ----------
create or replace function public.fbtb_follow_members(
  p_target text,
  p_count integer
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_target uuid;
  v_asked integer := greatest(1, least(coalesce(p_count, 0), 1000000));
  v_available integer;
  v_added integer := 0;
  v_round integer := 0;
  v_start timestamptz := clock_timestamp();
  v_chunk integer := 5000;
  v_budget integer := 20000;
  v_total_added integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu islem yalnizca kurucuya acik'; end if;

  perform set_config('statement_timeout', '120s', true);

  select id into v_target from public.profiles
   where lower(username) = lower(trim(coalesce(p_target, '')))
   limit 1;

  if v_target is null or v_target = public.fbtb_id() then
    return jsonb_build_object('ok', false, 'error', 'no_user');
  end if;

  loop
    exit when v_total_added >= v_asked;

    with picked as (
      select m.id
        from public.fbtb_members m
       where not exists (
         select 1 from public.follows f
          where f.follower_id = m.id and f.following_id = v_target
       )
       order by m.created_at
       limit least(v_chunk, v_asked - v_total_added)
    ), ins as (
      insert into public.follows (follower_id, following_id)
      select picked.id, v_target from picked
      on conflict do nothing
      returning 1
    )
    select count(*) into v_added from ins;

    exit when coalesce(v_added, 0) <= 0;

    v_total_added := v_total_added + v_added;
    v_round := v_round + 1;

    exit when extract(epoch from (clock_timestamp() - v_start)) * 1000 >= v_budget;
  end loop;

  select count(*) into v_available
    from public.fbtb_members m
   where not exists (
     select 1 from public.follows f
      where f.follower_id = m.id and f.following_id = v_target
   );

  if v_total_added = 0 and v_available < v_asked then
    return jsonb_build_object(
      'ok', false, 'error', 'insufficient',
      'available', v_available, 'requested', v_asked
    );
  end if;

  return jsonb_build_object(
    'ok', true,
    'added', v_total_added,
    'remaining', greatest(v_asked - v_total_added, 0),
    'available', v_available,
    'username', (select username from public.profiles where id = v_target)
  );
end; $$;
grant execute on function public.fbtb_follow_members(text, integer) to authenticated;
alter function public.fbtb_follow_members(text, integer) set statement_timeout = '120s';

-- ---------- Verilen takipleri kaldır ----------
create or replace function public.fbtb_unfollow_members(
  p_target text,
  p_count integer default null,
  p_all boolean default false
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_target uuid;
  v_total integer;
  v_removed integer := 0;
  v_count integer := greatest(1, least(coalesce(p_count, 0), 1000000));
begin
  if not public.is_owner() then raise exception 'Bu islem yalnizca kurucuya acik'; end if;

  perform set_config('statement_timeout', '120s', true);

  select id into v_target from public.profiles
   where lower(username) = lower(trim(coalesce(p_target, '')))
   limit 1;

  if v_target is null then
    return jsonb_build_object('ok', false, 'error', 'no_user');
  end if;

  if coalesce(p_all, false) then
    delete from public.follows f
     using public.fbtb_members m
     where m.id = f.follower_id
       and f.following_id = v_target;
    get diagnostics v_removed = row_count;
  else
    with picked as (
      select f.follower_id
        from public.follows f
        join public.fbtb_members m on m.id = f.follower_id
       where f.following_id = v_target
       order by f.created_at desc
       limit v_count
    )
    delete from public.follows f
     using picked p
     where f.follower_id = p.follower_id
       and f.following_id = v_target;
    get diagnostics v_removed = row_count;
  end if;

  select count(*) into v_total
    from public.follows f
    join public.fbtb_members m on m.id = f.follower_id
   where f.following_id = v_target;

  return jsonb_build_object(
    'ok', true,
    'removed', v_removed,
    'remaining', v_total,
    'username', (select username from public.profiles where id = v_target)
  );
end; $$;
grant execute on function public.fbtb_unfollow_members(text, integer, boolean) to authenticated;
alter function public.fbtb_unfollow_members(text, integer, boolean) set statement_timeout = '120s';

notify pgrst, 'reload schema';
