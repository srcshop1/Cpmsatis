-- =====================================================================
--  FBTB: verilen takipçileri kaldır
--  (sistem üzerinden bir kullanıcıya verilmiş sahte üye takiplerini siler)
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

create or replace function public.fbtb_unfollow_members(
  p_target text,
  p_count integer default null,
  p_all boolean default false
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_target uuid;
  v_total integer;
  v_removed integer := 0;
  v_count integer := greatest(1, least(coalesce(p_count, 0), 1000));
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select id into v_target from public.profiles
   where lower(username) = lower(trim(coalesce(p_target, '')))
   limit 1;

  if v_target is null then
    return jsonb_build_object('ok', false, 'error', 'no_user');
  end if;

  select count(*) into v_total
    from public.follows f
    join public.fbtb_members m on m.id = f.follower_id
   where f.following_id = v_target;

  if v_total = 0 then
    return jsonb_build_object('ok', false, 'error', 'none', 'remaining', 0);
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

  return jsonb_build_object(
    'ok', true,
    'removed', v_removed,
    'remaining', (
      select count(*)
        from public.follows f
        join public.fbtb_members m on m.id = f.follower_id
       where f.following_id = v_target
    ),
    'username', (select username from public.profiles where id = v_target)
  );
end; $$;
grant execute on function public.fbtb_unfollow_members(text, integer, boolean) to authenticated;

-- Menu durumunda yeni alanlar kullanılabilsin diye hazırlık (jsonb serbest)
notify pgrst, 'reload schema';
