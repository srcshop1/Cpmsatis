-- =====================================================================
--  BOT GÜNCELLEME 5
--  1) Anket sonuçlarını gönderme onarıldı (açık anketi zorla bitirme dahil).
--  2) Bot görselleri için depo (storage) yedeği: bot klasörüne yazma izni.
--  Supabase > SQL Editor'e yapıştırıp BİR KEZ çalıştır (tekrar çalıştırılabilir).
-- =====================================================================

-- ---------- 1) ANKET SONUÇLANDIRICI (jsonb döner) ----------
drop function if exists public.bot_survey_finalize(uuid);

create or replace function public.bot_survey_finalize(p_survey uuid, p_force boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_row public.bot_surveys;
  v_target uuid;
  v_counts jsonb;
  v_total integer;
  v_meta jsonb;
  v_sent integer := 0;
  v_forced boolean := false;
begin
  if not public.is_owner()
     and coalesce(current_setting('app.bot_worker', true), 'off') <> 'on' then
    raise exception 'Bu işlem yalnızca kurucuya açık';
  end if;

  select * into v_row from public.bot_surveys where id = p_survey;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;

  if v_row.results_sent then
    return jsonb_build_object('ok', false, 'error', 'already_sent', 'sent', 0);
  end if;

  if v_row.ends_at > now() then
    if not coalesce(p_force, false) then
      return jsonb_build_object('ok', false, 'error', 'still_open', 'ends_at', v_row.ends_at);
    end if;
    update public.bot_surveys set ends_at = now() where id = p_survey;
    v_forced := true;
  end if;

  select coalesce(jsonb_agg(cnt order by idx), '[]'::jsonb) into v_counts
  from (
    select g.idx, count(v.user_id)::int as cnt
    from generate_series(0, greatest(jsonb_array_length(v_row.options) - 1, 0)) as g(idx)
    left join public.bot_survey_votes v
      on v.survey_id = v_row.id and v.option_index = g.idx
    group by g.idx
  ) q;

  select count(*)::int into v_total
    from public.bot_survey_votes v
   where v.survey_id = p_survey;

  v_meta := jsonb_build_object(
    'survey_id', v_row.id,
    'title', v_row.title,
    'options', v_row.options,
    'counts', v_counts,
    'total', v_total,
    'ends_at', v_row.ends_at
  );

  -- Hedefler: anket hedef tablosu + gönderilmiş mesajlardan çıkarılan kişiler
  for v_target in
    select s.user_id from (
      select t.user_id
        from public.bot_survey_targets t
       where t.survey_id = p_survey
      union
      select case when c.user_a = public.bot_id() then c.user_b else c.user_a end
        from public.messages m
        join public.conversations c on c.id = m.conversation_id
       where m.sender_id = public.bot_id()
         and m.kind = 'survey'
         and m.meta ->> 'survey_id' = p_survey::text
    ) s
  loop
    perform public.bot_send_to(
      v_target,
      'Anket sonuçlandı: ' || v_row.title,
      'survey_result',
      v_meta
    );
    v_sent := v_sent + 1;
  end loop;

  update public.bot_surveys set results_sent = true where id = p_survey;

  return jsonb_build_object(
    'ok', true,
    'sent', v_sent,
    'total', v_total,
    'forced', v_forced
  );
end; $$;
grant execute on function public.bot_survey_finalize(uuid, boolean) to authenticated;

-- Otomatik gönderim (sayfa açılışında) yeni imzaya uyacak
create or replace function public.bot_survey_sync()
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_row record;
  v_total integer := 0;
  v_res jsonb;
begin
  perform set_config('app.bot_worker', 'on', true);
  for v_row in
    select id from public.bot_surveys
     where results_sent = false and ends_at <= now()
     order by ends_at
     limit 25
  loop
    v_res := public.bot_survey_finalize(v_row.id, false);
    v_total := v_total + coalesce((v_res ->> 'sent')::int, 0);
  end loop;
  perform set_config('app.bot_worker', 'off', true);
  return v_total;
end; $$;
grant execute on function public.bot_survey_sync() to authenticated;

-- ---------- 2) BOT GÖRSELLERİ İÇİN DEPO İZNİ ----------
-- Panel görselleri artık "kullanıcı_id/bot/..." klasörüne yüklüyor.
-- Ek güvence: yönetici/ kurucu da doğrudan "bot/" klasörüne yazabilsin.
drop policy if exists "Bot görselleri yüklenir" on storage.objects;
create policy "Bot görselleri yüklenir" on storage.objects for insert to authenticated
  with check (
    bucket_id = 'listing-images'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.is_staff()
    )
  );

drop policy if exists "Bot görselleri güncellenir" on storage.objects;
create policy "Bot görselleri güncellenir" on storage.objects for update to authenticated
  using (
    bucket_id = 'listing-images'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.is_staff()
    )
  )
  with check (
    bucket_id = 'listing-images'
    and (
      (storage.foldername(name))[1] = auth.uid()::text
      or public.is_staff()
    )
  );

notify pgrst, 'reload schema';
