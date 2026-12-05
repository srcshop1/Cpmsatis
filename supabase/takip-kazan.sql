-- =====================================================================
--  Lumi Bot — TAKİP ET · KAZAN
--  Supabase > SQL Editor > yapıştır > RUN
-- =====================================================================

create table if not exists public.follow_campaigns (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null,
  targets uuid[] not null default '{}',
  target_names text[] not null default '{}',
  reward jsonb not null default '{}'::jsonb,
  reward_label text not null default '',
  winners_limit integer,
  leave_allowed boolean not null default true,
  winners integer not null default 0,
  created_by uuid,
  created_at timestamptz not null default now()
);
alter table public.follow_campaigns enable row level security;
drop policy if exists "kampanya herkese okunur" on public.follow_campaigns;
create policy "kampanya herkese okunur" on public.follow_campaigns for select using (true);

create table if not exists public.follow_campaign_claims (
  campaign_id uuid not null references public.follow_campaigns (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  claimed_at timestamptz not null default now(),
  primary key (campaign_id, user_id)
);
alter table public.follow_campaign_claims enable row level security;
drop policy if exists "kendi odulu" on public.follow_campaign_claims;
create policy "kendi odulu" on public.follow_campaign_claims
  for select using (user_id = auth.uid());

create table if not exists public.user_perks (
  user_id uuid not null references public.profiles (id) on delete cascade,
  perk text not null,
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (user_id, perk)
);
alter table public.user_perks enable row level security;

-- ---------- Ödül etiketi ----------
create or replace function public.campaign_reward_label(p_reward jsonb)
returns text language sql immutable as $$
  select case coalesce(p_reward ->> 'kind', '')
    when 'frame' then 'Çerçeve: ' || coalesce(p_reward ->> 'value', '-')
    when 'tag' then 'Rozet: ' || coalesce(p_reward ->> 'value', '-')
    when 'role' then 'Rol: ' || coalesce(p_reward ->> 'value', '-')
    when 'vip' then 'VIP · ' || case coalesce(p_reward ->> 'period', 'permanent')
        when 'hourly' then coalesce(p_reward ->> 'amount', '1') || ' saat'
        when 'daily' then coalesce(p_reward ->> 'amount', '1') || ' gün'
        when 'weekly' then coalesce(p_reward ->> 'amount', '1') || ' hafta'
        when 'monthly' then coalesce(p_reward ->> 'amount', '1') || ' ay'
        else 'kalıcı' end
    when 'premium' then 'Premium · ' || case coalesce(p_reward ->> 'period', 'permanent')
        when 'hourly' then coalesce(p_reward ->> 'amount', '1') || ' saat'
        when 'daily' then coalesce(p_reward ->> 'amount', '1') || ' gün'
        when 'weekly' then coalesce(p_reward ->> 'amount', '1') || ' hafta'
        when 'monthly' then coalesce(p_reward ->> 'amount', '1') || ' ay'
        else 'kalıcı' end
    else 'Ödül'
  end;
$$;

-- ---------- Kampanya oluştur + herkese Lumi mesajı ----------
create or replace function public.campaign_create(
  p_title text,
  p_body text,
  p_targets text[],
  p_reward jsonb,
  p_winners integer default null,
  p_leave_allowed boolean default true
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ids uuid[];
  v_names text[];
  v_id uuid;
  v_label text;
  v_meta jsonb;
  v_user uuid;
  v_sent integer := 0;
begin
  if not public.is_owner() then
    raise exception 'Bu işlem yalnızca kurucuya açık';
  end if;
  if coalesce(btrim(p_title), '') = '' then raise exception 'Başlık boş olamaz'; end if;
  if coalesce(btrim(p_body), '') = '' then raise exception 'Mesaj boş olamaz'; end if;
  if p_targets is null or cardinality(p_targets) < 1 then
    raise exception 'En az 1 takip edilecek kullanıcı seç';
  end if;
  if cardinality(p_targets) > 1000 then
    raise exception 'En fazla 1000 kullanıcı seçilebilir';
  end if;

  select array_agg(p.id order by p.username), array_agg(p.username order by p.username)
    into v_ids, v_names
    from public.profiles p
   where lower(p.username) = any (select lower(unnest(p_targets)));

  if v_ids is null then raise exception 'Seçilen kullanıcılar bulunamadı'; end if;

  v_label := public.campaign_reward_label(coalesce(p_reward, '{}'::jsonb));

  insert into public.follow_campaigns
    (title, body, targets, target_names, reward, reward_label, winners_limit, leave_allowed, created_by)
  values
    (left(btrim(p_title), 120), left(btrim(p_body), 2000), v_ids, v_names,
     coalesce(p_reward, '{}'::jsonb), v_label, p_winners, coalesce(p_leave_allowed, true), auth.uid())
  returning id into v_id;

  v_meta := jsonb_build_object(
    'campaign', v_id,
    'title', left(btrim(p_title), 120),
    'body', left(btrim(p_body), 2000),
    'reward', v_label,
    'winners_limit', p_winners,
    'winners', 0,
    'targets', to_jsonb(v_names),
    'leave_allowed', coalesce(p_leave_allowed, true)
  );

  for v_user in
    select p.id from public.profiles p
     where coalesce(p.is_bot, false) = false
       and coalesce(p.banned, false) = false
  loop
    perform public.bot_send_to(v_user, left(btrim(p_title), 120), 'follow_campaign', v_meta);
    v_sent := v_sent + 1;
  end loop;

  return jsonb_build_object('ok', true, 'id', v_id, 'sent', v_sent, 'targets', cardinality(v_ids));
end; $$;
grant execute on function public.campaign_create(text, text, text[], jsonb, integer, boolean) to authenticated;

-- ---------- Hepsini takip et ----------
create or replace function public.campaign_follow_all(p_campaign uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_targets uuid[];
  v_added integer := 0;
begin
  if auth.uid() is null then raise exception 'Giriş gerekli'; end if;

  select targets into v_targets from public.follow_campaigns where id = p_campaign;
  if v_targets is null then raise exception 'Kampanya bulunamadı'; end if;

  insert into public.follows (follower_id, following_id)
  select auth.uid(), t
    from unnest(v_targets) t
   where t <> auth.uid()
  on conflict do nothing;
  get diagnostics v_added = row_count;

  return jsonb_build_object('ok', true, 'followed', v_added);
end; $$;
grant execute on function public.campaign_follow_all(uuid) to authenticated;

-- ---------- Ödülü kazan ----------
create or replace function public.campaign_claim(p_campaign uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_c public.follow_campaigns;
  v_missing text[];
  v_reward jsonb;
  v_kind text;
  v_value text;
  v_period text;
  v_amount integer;
  v_expires timestamptz;
  v_me uuid := auth.uid();
begin
  if v_me is null then raise exception 'Giriş gerekli'; end if;

  select * into v_c from public.follow_campaigns where id = p_campaign;
  if v_c.id is null then raise exception 'Kampanya bulunamadı'; end if;

  if exists (select 1 from public.follow_campaign_claims where campaign_id = p_campaign and user_id = v_me) then
    return jsonb_build_object('ok', false, 'error', 'Bu ödülü zaten aldın.');
  end if;

  if v_c.winners_limit is not null and v_c.winners >= v_c.winners_limit then
    return jsonb_build_object('ok', false, 'error', 'Kazanan limiti doldu.');
  end if;

  -- takip kontrolü
  if cardinality(v_c.targets) > 0 then
    select array_agg(t.uid) into v_missing
      from unnest(v_c.targets) t(uid)
     where not exists (
       select 1 from public.follows f
        where f.follower_id = v_me and f.following_id = t.uid
     );

    if v_missing is not null and cardinality(v_missing) > 0 then
      return jsonb_build_object(
        'ok', false,
        'error', 'Önce tüm hesapları takip etmelisin (' || cardinality(v_missing) || ' eksik).',
        'missing', cardinality(v_missing)
      );
    end if;
  end if;

  v_reward := v_c.reward;
  v_kind := coalesce(v_reward ->> 'kind', '');
  v_value := coalesce(v_reward ->> 'value', '');
  v_period := coalesce(v_reward ->> 'period', 'permanent');
  v_amount := greatest(1, coalesce((v_reward ->> 'amount')::int, 1));

  v_expires := case v_period
    when 'hourly' then now() + (v_amount || ' hours')::interval
    when 'daily' then now() + (v_amount || ' days')::interval
    when 'weekly' then now() + (v_amount || ' weeks')::interval
    when 'monthly' then now() + (v_amount || ' months')::interval
    else null
  end;

  if v_kind = 'frame' then
    update public.profiles set equipped_frame = v_value where id = v_me;

  elsif v_kind = 'tag' then
    begin
      insert into public.user_tags (user_id, tag) values (v_me, v_value)
      on conflict do nothing;
    exception when others then null;
    end;

  elsif v_kind = 'role' then
    begin
      insert into public.user_roles (user_id, role) values (v_me, v_value)
      on conflict (user_id) do update set role = excluded.role;
    exception when others then null;
    end;

  elsif v_kind in ('vip', 'premium') then
    begin
      insert into public.user_tags (user_id, tag) values (v_me, v_kind)
      on conflict do nothing;
    exception when others then null;
    end;
    insert into public.user_perks (user_id, perk, expires_at)
    values (v_me, v_kind, v_expires)
    on conflict (user_id, perk) do update set expires_at = excluded.expires_at;
  end if;

  insert into public.follow_campaign_claims (campaign_id, user_id) values (p_campaign, v_me)
  on conflict do nothing;

  update public.follow_campaigns set winners = winners + 1 where id = p_campaign;

  return jsonb_build_object('ok', true, 'reward', v_c.reward_label);
end; $$;
grant execute on function public.campaign_claim(uuid) to authenticated;

-- ---------- Takip zorunluluğunu kaldır ----------
create or replace function public.campaign_clear_targets(p_campaign uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  update public.follow_campaigns
     set targets = '{}', target_names = '{}', leave_allowed = true
   where id = p_campaign;

  return jsonb_build_object('ok', true);
end; $$;
grant execute on function public.campaign_clear_targets(uuid) to authenticated;

-- ---------- Takip bırakma (izin verilen kampanyalarda) ----------
create or replace function public.campaign_unfollow(p_campaign uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_c public.follow_campaigns;
begin
  if auth.uid() is null then raise exception 'Giriş gerekli'; end if;

  select * into v_c from public.follow_campaigns where id = p_campaign;
  if v_c.id is null then raise exception 'Kampanya bulunamadı'; end if;
  if not v_c.leave_allowed then
    return jsonb_build_object('ok', false, 'error', 'Bu kampanyada takip zorunlu, bırakılamaz.');
  end if;

  delete from public.follows f
   using unnest(v_c.targets) t(uid)
   where f.follower_id = auth.uid() and f.following_id = t.uid;

  return jsonb_build_object('ok', true);
end; $$;
grant execute on function public.campaign_unfollow(uuid) to authenticated;

notify pgrst, 'reload schema';

-- ---------- Gönderilen kampanyaları listele / sil ----------
create or replace function public.campaign_list()
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  return jsonb_build_object('ok', true, 'campaigns', coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', c.id,
      'title', c.title,
      'reward_label', c.reward_label,
      'targets', cardinality(c.targets),
      'winners', c.winners,
      'winners_limit', c.winners_limit,
      'leave_allowed', c.leave_allowed,
      'created_at', c.created_at
    ) order by c.created_at desc)
    from public.follow_campaigns c
  ), '[]'::jsonb));
end; $$;
grant execute on function public.campaign_list() to authenticated;

create or replace function public.campaign_delete(p_campaign uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then raise exception 'Bu işlem yalnızca kurucuya açık'; end if;

  -- tüm sohbetlerdeki kampanya mesajları da silinir
  delete from public.messages m
   where m.kind = 'follow_campaign'
     and m.meta ->> 'campaign' = p_campaign::text;

  delete from public.follow_campaigns where id = p_campaign;
  return jsonb_build_object('ok', true);
end; $$;
grant execute on function public.campaign_delete(uuid) to authenticated;

notify pgrst, 'reload schema';
