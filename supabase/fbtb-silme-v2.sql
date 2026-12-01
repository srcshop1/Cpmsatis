-- =====================================================================
--  FBTB: güvenilir toplu silme
--  - Sahte üyeler artık e-posta işaretinden bulunur (fbtb.…@cpmsatis.local),
--    bu yüzden kayıt defteri (fbtb_members) bozulsa da hepsi silinir.
--  - Tek çağrı 15 saniye boyunca 2.000'lik parçalarla siler,
--    sonucu {deleted, remaining} olarak döner.
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar edilebilir).
-- =====================================================================

create or replace function public.fbtb_delete_fake(
  p_chunk integer default 2000,
  p_budget_ms integer default 15000
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_chunk integer := greatest(50, least(coalesce(p_chunk, 2000), 5000));
  v_budget integer := greatest(1000, least(coalesce(p_budget_ms, 15000), 60000));
  v_start timestamptz := clock_timestamp();
  v_ids uuid[];
  v_deleted integer := 0;
  v_round integer := 0;
  v_remaining integer;
begin
  if not public.is_owner() then raise exception 'Bu islem yalnizca kurucuya acik'; end if;

  perform set_config('statement_timeout', '120s', true);

  -- Silme sürerken bekleyen üretimi durdur
  update public.fbtb_batches
     set requested = made,
         next_run_at = now() + interval '100 years'
   where made < requested;

  loop
    select array_agg(t.id) into v_ids
      from (
        select p.id
          from public.profiles p
         where p.email like 'fbtb.%@cpmsatis.local'
         order by p.created_at
         limit v_chunk
      ) t;

    exit when v_ids is null;

    delete from public.fbtb_members where id = any(v_ids);
    delete from public.profiles where id = any(v_ids);
    delete from auth.users where id = any(v_ids);
    get diagnostics v_round = row_count;

    v_deleted := v_deleted + greatest(coalesce(v_round, 0), 0);

    exit when extract(epoch from (clock_timestamp() - v_start)) * 1000 >= v_budget;
  end loop;

  select count(*) into v_remaining
    from public.profiles
   where email like 'fbtb.%@cpmsatis.local';

  return jsonb_build_object(
    'ok', true,
    'deleted', v_deleted,
    'remaining', v_remaining
  );
end; $$;
grant execute on function public.fbtb_delete_fake(integer, integer) to authenticated;

alter function public.fbtb_delete_fake(integer, integer) set statement_timeout = '120s';

notify pgrst, 'reload schema';
