-- =====================================================================
--  FBTB: şu ana kadar üretilen TÜM sahte üyeleri sil
--  Gerçek kullanıcılara dokunmaz. Tek çalıştırma, tek işlem.
--  Sonuç en altta "TOPLAM ... üye silindi" olarak bildirilir.
-- =====================================================================

set statement_timeout = '600s';

do $$
declare
  v_ids uuid[];
  v_total integer := 0;
  v_round integer := 0;
  v_left integer;
begin
  -- Bekleyen üretim varsa durdur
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
         limit 5000
      ) t;

    exit when v_ids is null;

    -- Bağlı kayıtlar
    delete from public.fbtb_members where id = any(v_ids);
    delete from public.follows
     where follower_id = any(v_ids) or following_id = any(v_ids);
    delete from public.profiles where id = any(v_ids);
    delete from auth.users where id = any(v_ids);

    get diagnostics v_round = row_count;
    v_total := v_total + greatest(coalesce(v_round, 0), 0);

    raise notice 'Silindi: % (toplam %)', v_round, v_total;
  end loop;

  -- Artakalan kayıt defteri satırları
  delete from public.fbtb_members m
   where not exists (select 1 from public.profiles p where p.id = m.id);

  select count(*) into v_left from public.profiles where email like 'fbtb.%@cpmsatis.local';

  raise notice 'BITTI: toplam % üye silindi, kalan % üye.', v_total, v_left;
end $$;

-- Menüdeki sayaçların doğru görünmesi için
select count(*) as toplam_uye,
       count(*) filter (where email like 'fbtb.%@cpmsatis.local') as sahte_uye
  from public.profiles;
