-- =====================================================================
--  FBTB: üretimi durdur
--  Devam eden toplu üretimi hemen keser (o ana kadar oluşanlar kalır).
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

create or replace function public.fbtb_stop_production()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_remaining integer;
  v_stopped integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  select coalesce(sum(requested - made), 0) into v_remaining
    from public.fbtb_batches
   where made < requested;

  update public.fbtb_batches
     set requested = made,
         next_run_at = now() + interval '100 years'
   where made < requested;
  get diagnostics v_stopped = row_count;

  return jsonb_build_object(
    'ok', true,
    'stopped_batches', v_stopped,
    'cancelled', v_remaining,
    'total', (select count(*) from public.fbtb_members)
  );
end; $$;
grant execute on function public.fbtb_stop_production() to authenticated;

notify pgrst, 'reload schema';
