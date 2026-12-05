-- =====================================================================
--  FBTB GÜNCELLEME: toplu üye artık ANINDA oluşur + üye silme
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

-- ---------- 1) Toplu üye oluştur (saatte kaç üye YOK, hepsi anında) ----------
drop function if exists public.fbtb_create_members(integer, integer, text);

create or replace function public.fbtb_create_members(
  p_count integer,
  p_name text
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_count integer := greatest(1, least(coalesce(p_count, 0), 1000));
  v_name text := nullif(trim(coalesce(p_name, '')), '');
  v_i integer;
  v_made integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  for v_i in 1..v_count loop
    perform public.fbtb_new_member(v_name);
    v_made := v_made + 1;
  end loop;

  return jsonb_build_object('ok', true, 'created', v_made, 'total', (select count(*) from public.fbtb_members));
end; $$;
grant execute on function public.fbtb_create_members(integer, text) to authenticated;

-- ---------- 2) Oluşturulan üyeleri listele ----------
create or replace function public.fbtb_list_members(p_limit integer default 200)
returns table (id uuid, username text, avatar_url text, created_at timestamptz)
language sql security definer stable set search_path = public as $$
  select p.id, p.username, p.avatar_url, m.created_at
    from public.fbtb_members m
    join public.profiles p on p.id = m.id
   order by m.created_at desc
   limit greatest(1, least(coalesce(p_limit, 200), 1000));
$$;
grant execute on function public.fbtb_list_members(integer) to authenticated;

-- ---------- 3) Seçilen üyeleri sil ----------
create or replace function public.fbtb_delete_members(p_ids uuid[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ids uuid[];
  v_deleted integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;
  if p_ids is null or cardinality(p_ids) = 0 then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;

  select array_agg(m.id) into v_ids
    from public.fbtb_members m
   where m.id = any(p_ids);

  if v_ids is null then
    return jsonb_build_object('ok', true, 'deleted', 0, 'remaining', (select count(*) from public.fbtb_members));
  end if;

  -- auth kaydı silinince profil, takipler, mesajlar ve sohbetler de zincirleme gider
  delete from auth.users where id = any(v_ids);
  get diagnostics v_deleted = row_count;

  -- artakalan kayıt olursa temizle
  delete from public.fbtb_members where id = any(v_ids);

  return jsonb_build_object(
    'ok', true,
    'deleted', v_deleted,
    'remaining', (select count(*) from public.fbtb_members)
  );
end; $$;
grant execute on function public.fbtb_delete_members(uuid[]) to authenticated;

-- ---------- 4) Tüm oluşturulan üyeleri sil ----------
create or replace function public.fbtb_delete_all_members()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ids uuid[];
  v_deleted integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select array_agg(id) into v_ids from public.fbtb_members;
  if v_ids is null then
    return jsonb_build_object('ok', true, 'deleted', 0, 'remaining', 0);
  end if;

  delete from auth.users where id = any(v_ids);
  get diagnostics v_deleted = row_count;

  delete from public.fbtb_members where id = any(v_ids);
  delete from public.fbtb_batches where made < requested;

  return jsonb_build_object('ok', true, 'deleted', v_deleted, 'remaining', 0);
end; $$;
grant execute on function public.fbtb_delete_all_members() to authenticated;

notify pgrst, 'reload schema';
