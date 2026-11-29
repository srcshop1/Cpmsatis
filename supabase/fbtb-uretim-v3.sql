-- =====================================================================
--  FBTB: "TypeError: Failed to fetch" düzeltmesi (üretim)
--  - "Oluştur" artık uzun istek yapmaz: 1.000'e kadar anında yazar,
--    fazlasını kuyruğa alır ve HEMEN döner.
--  - Kuyruk, menü açıkken 5.000'lik kısa isteklerle ilerler.
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar edilebilir).
-- =====================================================================

drop function if exists public.fbtb_create_members(integer, text, boolean);
drop function if exists public.fbtb_create_members(integer, text);

create or replace function public.fbtb_create_members(
  p_count integer,
  p_name text,
  p_visible boolean default false
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_count integer := greatest(1, least(coalesce(p_count, 0), 1000000));
  v_name text := nullif(trim(coalesce(p_name, '')), '');
  v_visible boolean := coalesce(p_visible, false);
  v_made integer := 0;
begin
  if not public.is_owner() then raise exception 'Bu islem yalnizca kurucuya acik'; end if;

  perform set_config('statement_timeout', '120s', true);

  -- Küçük istek: anında yaz
  if v_count <= 1000 then
    v_made := public.fbtb_bulk_members(v_name, v_visible, v_count);
    return jsonb_build_object(
      'ok', true,
      'created', v_made,
      'queued', greatest(v_count - v_made, 0),
      'total', (select count(*) from public.fbtb_members)
    );
  end if;

  -- Büyük istek: yalnızca kuyruğa al, uzun istek yapma
  insert into public.fbtb_batches (owner_id, requested, per_hour, made, name_template, next_run_at, visible_in_panel)
  values (auth.uid(), v_count, 5000, 0, v_name, now(), v_visible);

  return jsonb_build_object(
    'ok', true,
    'created', 0,
    'queued', v_count,
    'total', (select count(*) from public.fbtb_members)
  );
end; $$;
grant execute on function public.fbtb_create_members(integer, text, boolean) to authenticated;
alter function public.fbtb_create_members(integer, text, boolean) set statement_timeout = '120s';

-- Kuyruk: çağrı başına 5.000 (hızlı istek, kopmaz)
create or replace function public.fbtb_tick()
returns integer language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_target constant integer := 5000;
  v_made integer := 0;
  v_need integer;
  v_created integer;
begin
  perform set_config('statement_timeout', '120s', true);

  for r in
    select * from public.fbtb_batches
     where made < requested
     order by created_at
     limit 3
  loop
    v_need := least(v_target - v_made, r.requested - r.made);
    exit when v_need <= 0;

    v_created := 0;
    begin
      v_created := public.fbtb_bulk_members(r.name_template, r.visible_in_panel, v_need);
    exception
      when others then
        v_created := 0;
    end;

    exit when coalesce(v_created, 0) <= 0;

    update public.fbtb_batches
       set made = made + v_created,
           next_run_at = now()
     where id = r.id;

    v_made := v_made + v_created;
    exit when v_made >= v_target;
  end loop;

  return v_made;
end; $$;
grant execute on function public.fbtb_tick() to authenticated;
alter function public.fbtb_tick() set statement_timeout = '120s';

notify pgrst, 'reload schema';
