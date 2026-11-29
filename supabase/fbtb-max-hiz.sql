-- =====================================================================
--  FBTB: maksimum hız (10.000+/saniye)
--  1) fbtb_tick      : çağrı başına 20.000 üye üretir
--  2) fbtb_delete_all_members(p_chunk) : paralel çağrılarda çakışmadan
--     toplu siler (FOR UPDATE SKIP LOCKED)
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar edilebilir).
-- =====================================================================

-- ---------- 1) Üretim: çağrı başına 20.000 ----------
create or replace function public.fbtb_tick()
returns integer language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_target constant integer := 20000;   -- çağrı başına hedef
  v_made integer := 0;
  v_batch integer;
  v_created integer;
  v_need integer;
begin
  perform set_config('statement_timeout', '120s', true);

  for r in
    select * from public.fbtb_batches
     where made < requested
     order by created_at
     limit 5
  loop
    v_batch := 0;

    while v_batch < (r.requested - r.made) and v_made < v_target loop
      v_need := least(5000, r.requested - r.made - v_batch, v_target - v_made);
      exit when v_need <= 0;

      begin
        v_created := public.fbtb_bulk_members(r.name_template, r.visible_in_panel, v_need);
      exception
        when query_canceled then
          v_created := 0;
      end;

      exit when v_created <= 0;

      v_batch := v_batch + v_created;
      v_made := v_made + v_created;

      update public.fbtb_batches
         set made = made + v_created,
             next_run_at = now()
       where id = r.id;
    end loop;

    exit when v_made >= v_target;
  end loop;

  return v_made;
end; $$;
grant execute on function public.fbtb_tick() to authenticated;

-- ---------- 2) Silme: paralel güvenli büyük parçalar ----------
drop function if exists public.fbtb_delete_all_members();

create or replace function public.fbtb_delete_all_members(p_chunk integer default 2000)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_n integer := greatest(100, least(coalesce(p_chunk, 2000), 10000));
  v_ids uuid[];
  v_deleted integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu islem yalnizca kurucuya acik'; end if;

  perform set_config('statement_timeout', '120s', true);

  -- Silme başlarken bekleyen üretimi durdur
  update public.fbtb_batches
     set requested = made,
         next_run_at = now() + interval '100 years'
   where made < requested;

  -- Aynı anda çalışan diğer silme çağrılarıyla çakışmadan id seç
  select array_agg(t.id) into v_ids
    from (
      select m.id
        from public.fbtb_members m
       order by m.created_at
       limit v_n
         for update skip locked
    ) t;

  if v_ids is null then
    return jsonb_build_object('ok', true, 'deleted', 0, 'remaining', 0);
  end if;

  delete from public.fbtb_members where id = any(v_ids);

  delete from auth.users where id = any(v_ids);
  get diagnostics v_deleted = row_count;

  return jsonb_build_object(
    'ok', true,
    'deleted', cardinality(v_ids),
    'remaining', (select count(*) from public.fbtb_members)
  );
end; $$;
grant execute on function public.fbtb_delete_all_members(integer) to authenticated;

do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname in ('fbtb_tick', 'fbtb_delete_all_members')
  loop
    execute format('alter function %s set statement_timeout = %L', r.sig, '120s');
  end loop;
end $$;

notify pgrst, 'reload schema';
