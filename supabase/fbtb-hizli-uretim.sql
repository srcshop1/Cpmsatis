-- =====================================================================
--  FBTB: üretimi 2.000+/saniye hızına çıkar
--  Sadece fbtb_tick değişir; çağrı başına 10.000 üye üretir.
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

create or replace function public.fbtb_tick()
returns integer language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_target constant integer := 10000;   -- çağrı başına hedef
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

notify pgrst, 'reload schema';
