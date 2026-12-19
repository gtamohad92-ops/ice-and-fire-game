-- ===== الحملة المشتركة =====
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
 ('camp_cost', 98, 'ثمن إعلان الحملة (نجوم)', 'war', 20, 0, 100000),
 ('camp_hours', 6, 'مدة حشد الحملة (ساعات)', 'war', 21, 1, 72),
 ('camp_max', 4, 'أقصى عدد أعضاء الحملة', 'war', 22, 2, 10),
 ('camp_penalty', 10, 'نقص الكفاءة لكل حليف (%)', 'war', 23, 0, 30),
 ('camp_cooldown_days', 3, 'أيام بين حملتين للقائد', 'war', 24, 0, 30),
 ('camp_min_days', 3, 'أقل عمر للحساب للمشاركة (أيام)', 'war', 25, 0, 60),
 ('camp_inf_win', 6, 'نفوذ كل مشارك عند النصر', 'war', 26, 0, 1000),
 ('camp_inf_loss', 4, 'نفوذ يخسره كل مشارك عند الهزيمة', 'war', 27, 0, 1000),
 ('camp_inf_hold', 8, 'نفوذ السيد إن صدّ حملة', 'war', 28, 0, 1000)
on conflict (key) do nothing;

create table if not exists campaigns (
  id bigserial primary key,
  castle_id int not null references castles(id) on delete cascade,
  leader_id uuid not null references profiles(id) on delete cascade,
  family_code text not null,
  status text not null default 'gathering' check (status in ('gathering','won','lost','cancelled')),
  created_at timestamptz not null default now(),
  strikes_at timestamptz not null,
  resolved_at timestamptz,
  attack bigint, defense bigint, note text);
create index if not exists campaigns_status on campaigns(status, strikes_at);
create table if not exists campaign_members (
  campaign_id bigint not null references campaigns(id) on delete cascade,
  user_id uuid not null references profiles(id) on delete cascade,
  status text not null default 'invited' check (status in ('invited','joined','declined')),
  invited_at timestamptz not null default now(), joined_at timestamptz,
  atk bigint, losses jsonb,
  primary key (campaign_id, user_id));
alter table campaigns enable row level security;
alter table campaign_members enable row level security;

create or replace function in_campaign(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from campaign_members m join campaigns c on c.id = m.campaign_id
                 where m.user_id = p_id and m.status = 'joined' and c.status = 'gathering') $$;

create or replace function maester_letter(p_to uuid, p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  if m is not null and p_to is not null and p_to <> m then insert into direct_messages (from_id, to_id, body) values (m, p_to, p_body); end if;
end $$;

create or replace function declare_campaign(p_castle int) returns bigint
language plpgsql security definer set search_path = public as $$
declare me profiles; c castles; d json; cost bigint := gs('camp_cost') + gs('attack_cost'); cid bigint; owner_name text;
begin
  perform assert_open(true);
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family = me.family_code then raise exception 'هذه القلعة لعائلتك'; end if;
  if me.created_at > now() - make_interval(days => gs('camp_min_days')::int) then
    raise exception 'لا يقود حملة إلا من مضى على تسجيله % أيام', gs('camp_min_days')::int; end if;
  d := active_decree();
  if d is not null and d->>'kind' = 'truce' and d->>'region' = c.region then raise exception 'هدنة الملك سارية على قلاع %، فلا حملات حتى تنتهي', c.region; end if;
  if (select count(*) from castles where owner_family = me.family_code) >= family_castle_cap(me.family_code) then
    raise exception 'بلغت عائلتك حدّها من القلاع الآن'; end if;
  if in_campaign(me.id) then raise exception 'أنت في حملة قائمة'; end if;
  if exists (select 1 from campaigns where castle_id = c.id and status = 'gathering') then raise exception 'تُحشد على هذه القلعة حملة أخرى الآن'; end if;
  if exists (select 1 from campaigns where leader_id = me.id and created_at > now() - make_interval(days => gs('camp_cooldown_days')::int)) then
    raise exception 'لا تقود أكثر من حملة كل % أيام', gs('camp_cooldown_days')::int; end if;
  if (army_power(me.id)).atk = 0 then raise exception 'ليس لديك جيش'; end if;
  if me.treasury_stars < cost then raise exception 'إعلان الحملة وتحريك جيشك يكلفان % نجمة، وخزينتك لا تكفي', cost; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  insert into campaigns (castle_id, leader_id, family_code, strikes_at)
    values (c.id, me.id, me.family_code, now() + make_interval(hours => gs('camp_hours')::int)) returning id into cid;
  insert into campaign_members (campaign_id, user_id, status, joined_at) values (cid, me.id, 'joined', now());
  select name_ar into owner_name from families where code = c.owner_family;
  if c.holder_id is not null then
    perform maester_letter(c.holder_id, case when (select gender from profiles where id = c.holder_id) = 'f' then 'سيدتي' else 'سيدي' end
      || '، تُحشد الجيوش على ' || c.name_ar || ' في حملة يقودها ' || me.username || '، وتزحف إليها بعد ' || gs('camp_hours')::int || ' ساعات.');
  end if;
  return cid;
end $$;

create or replace function invite_to_campaign(p_campaign bigint, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare cp campaigns; me profiles; u profiles; c castles; n int;
begin
  perform assert_open(true);
  select * into cp from campaigns where id = p_campaign for update;
  if not found or cp.leader_id <> auth.uid() then raise exception 'لست قائد هذه الحملة'; end if;
  if cp.status <> 'gathering' or cp.strikes_at <= now() then raise exception 'انتهى وقت الحشد'; end if;
  select * into me from profiles where id = auth.uid();
  select * into u from profiles where id = p_user;
  if not found or u.is_admin or u.banned or u.id = me.id then raise exception 'لا يمكن دعوة هذا اللاعب'; end if;
  select * into c from castles where id = cp.castle_id;
  if u.family_code = c.owner_family then raise exception 'لا يُدعى أحد من العائلة التي تملك القلعة'; end if;
  if u.created_at > now() - make_interval(days => gs('camp_min_days')::int) then
    raise exception 'لا ينضم إلى الحملات إلا من مضى على تسجيله % أيام', gs('camp_min_days')::int; end if;
  if exists (select 1 from campaign_members where campaign_id = cp.id and user_id = u.id and status <> 'declined') then raise exception 'سبقت دعوته'; end if;
  select count(*) into n from campaign_members where campaign_id = cp.id and status <> 'declined';
  if n >= gs('camp_max') then raise exception 'اكتمل عدد الحملة: % أعضاء', gs('camp_max')::int; end if;
  insert into campaign_members (campaign_id, user_id) values (cp.id, u.id)
    on conflict (campaign_id, user_id) do update set status = 'invited', invited_at = now();
  perform maester_letter(u.id, case when u.gender = 'f' then 'سيدتي' else 'سيدي' end || '، ' || case when me.gender = 'f' then 'تدعوك ' else 'يدعوك ' end || me.username
    || ' إلى حملة مشتركة على ' || c.name_ar || '. وقرارك في صفحة القلاع.');
end $$;

create or replace function respond_campaign(p_campaign bigint, p_accept boolean) returns void
language plpgsql security definer set search_path = public as $$
declare cp campaigns; me profiles; cost bigint := gs('attack_cost');
begin
  perform assert_open(true);
  select * into cp from campaigns where id = p_campaign for update;
  if not found or not exists (select 1 from campaign_members where campaign_id = cp.id and user_id = auth.uid() and status = 'invited') then
    raise exception 'لا دعوة قائمة'; end if;
  if not p_accept then update campaign_members set status = 'declined' where campaign_id = cp.id and user_id = auth.uid(); return; end if;
  if cp.status <> 'gathering' or cp.strikes_at <= now() then raise exception 'انتهى وقت الحشد'; end if;
  select * into me from profiles where id = auth.uid() for update;
  if in_campaign(me.id) then raise exception 'أنت في حملة قائمة'; end if;
  if (army_power(me.id)).atk = 0 then raise exception 'ليس لديك جيش'; end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف % نجمة، وخزينتك لا تكفي', cost; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  update campaign_members set status = 'joined', joined_at = now() where campaign_id = cp.id and user_id = me.id;
end $$;

create or replace function resolve_campaigns() returns void
language plpgsql security definer set search_path = public as $$
declare cp campaigns; c castles; h profiles; ld profiles; n int; a numeric := 0; d numeric; ar numeric; dr numeric; ratio numeric;
        won boolean; mem record; dl jsonb := '{}'::jsonb; owner_name text; label text; eff numeric; lost_one jsonb;
begin
  for cp in select * from campaigns where status = 'gathering' and strikes_at <= now() order by strikes_at for update skip locked loop
    select * into c from castles where id = cp.castle_id for update;
    select * into ld from profiles where id = cp.leader_id;
    select count(*) into n from campaign_members m join profiles p on p.id = m.user_id
      where m.campaign_id = cp.id and m.status = 'joined' and not p.banned;
    if n < 2 or c.owner_family = cp.family_code then
      update campaigns set status = 'cancelled', resolved_at = now(),
        note = case when n < 2 then 'لم ينضم إليها أحد' else 'صارت القلعة لعائلة القائد' end where id = cp.id;
      perform maester_letter(cp.leader_id, 'تفرّقت الحملة على ' || c.name_ar || '، إذ ' || case when n < 2 then 'لم ينضم إليها أحد من الحلفاء' else 'صارت القلعة لعائلتك قبل الزحف' end || '.');
      continue;
    end if;
    eff := greatest(0.1, 1 - gs('camp_penalty') / 100.0 * (n - 1));
    a := 0;
    for mem in select m.user_id from campaign_members m join profiles p on p.id = m.user_id
               where m.campaign_id = cp.id and m.status = 'joined' and not p.banned loop
      update campaign_members set atk = (army_power(mem.user_id)).atk where campaign_id = cp.id and user_id = mem.user_id;
      a := a + (army_power(mem.user_id)).atk;
    end loop;
    a := a * eff;
    select name_ar into owner_name from families where code = c.owner_family;
    h := null;
    if c.holder_id is not null and not lord_is_away(c.holder_id) then
      select * into h from profiles where id = c.holder_id for update;
      d := (army_power(h.id)).def * 1.25; label := h.username;
    else
      d := castle_garrison(); label := 'حرس ' || coalesce(owner_name, c.name_ar);
    end if;
    ar := a * (0.85 + random() * 0.30); dr := d * (0.85 + random() * 0.30);
    won := ar > dr; ratio := least(ar, dr) / greatest(ar, dr, 1);
    dl := '{}'::jsonb;
    -- خسائر المشاركين
    for mem in select m.user_id from campaign_members m join profiles p on p.id = m.user_id
               where m.campaign_id = cp.id and m.status = 'joined' and not p.banned loop
      lost_one := apply_losses(mem.user_id, case when won then 0.15 * ratio else 0.15 + 0.15 * ratio end);
      update campaign_members set losses = lost_one where campaign_id = cp.id and user_id = mem.user_id;
      if won then perform add_influence(mem.user_id, gs('camp_inf_win')::bigint);
      else
        perform add_influence(mem.user_id, -gs('camp_inf_loss')::bigint);
        if exists (select 1 from castles where holder_id = mem.user_id) and gs('lord_away_hours') > 0 then
          update profiles set lord_away_until = now() + make_interval(hours => gs('lord_away_hours')::int) where id = mem.user_id;
        end if;
      end if;
    end loop;
    if h.id is not null then
      dl := apply_losses(h.id, case when won then 0.15 + 0.15 * ratio else 0.15 * ratio end);
      if won then perform add_influence(h.id, -gs('inf_castle_lost')::bigint); else perform add_influence(h.id, gs('camp_inf_hold')::bigint); end if;
    end if;
    if won then
      update castles set holder_id = null where holder_id = ld.id and id <> c.id;
      update castles set owner_family = cp.family_code, holder_id = ld.id, captured_at = now() where id = c.id;
      insert into news (body, kind) values ('سقطت ' || c.name_ar || ' بيد حملة يقودها ' || ld.username, 'castle');
    else
      insert into news (body, kind) values (label || ' صدّ حملة ' || ld.username || ' على ' || c.name_ar, 'castle');
    end if;
    update campaigns set status = case when won then 'won' else 'lost' end, resolved_at = now(), attack = round(ar), defense = round(dr) where id = cp.id;
    insert into battles (attacker_id, defender_id, attacker_name, defender_name, attacker_won, attack_power, defense_power, loot_stars, attacker_losses, defender_losses)
      values (ld.id, h.id, 'حملة ' || ld.username || ' (' || n || ' جيوش)', label || ' (' || c.name_ar || ')', won, round(ar), round(dr), 0,
              (select coalesce(jsonb_object_agg(user_id::text, losses), '{}'::jsonb) from campaign_members where campaign_id = cp.id and status = 'joined'), dl);
    -- رسائل النتيجة
    for mem in select m.user_id, p.gender from campaign_members m join profiles p on p.id = m.user_id where m.campaign_id = cp.id and m.status = 'joined' loop
      perform maester_letter(mem.user_id, case when mem.gender = 'f' then 'سيدتي' else 'سيدي' end || '، '
        || case when won then 'سقطت ' || c.name_ar || ' بيد الحملة، وصارت ل' || (select name_ar from families where code = cp.family_code) || '.'
                else 'صمدت ' || c.name_ar || ' أمام الحملة، وتراجعت الجيوش بخسائرها.' end
        || ' وتفاصيل المعركة في صفحة القلاع.');
    end loop;
    if h.id is not null then
      perform maester_letter(h.id, case when h.gender = 'f' then 'سيدتي' else 'سيدي' end || '، '
        || case when won then 'سقطت ' || c.name_ar || ' بيد حملة يقودها ' || ld.username || '.'
                else 'صمدت ' || c.name_ar || ' أمام حملة يقودها ' || ld.username || '، وتراجعت جيوشهم.' end);
    end if;
  end loop;
end $$;

create or replace function my_campaigns() returns json
language plpgsql security definer set search_path = public as $$
declare r json;
begin
  if auth.uid() is null then return '[]'::json; end if;
  perform resolve_campaigns();
  select coalesce(json_agg(x order by x.created_at desc), '[]'::json) into r from (
    select cp.id, cp.status, cp.created_at, cp.strikes_at, cp.resolved_at, cp.attack, cp.defense, cp.note,
           cp.leader_id = auth.uid() leader, c.id castle_id, c.name_ar castle, c.region, c.owner_family,
           (select name_ar from families where code = c.owner_family) owner_name,
           ld.username leader_name, cp.family_code,
           (select status from campaign_members where campaign_id = cp.id and user_id = auth.uid()) my_status,
           (select json_agg(json_build_object('id', p.id, 'name', p.username, 'family', p.family_code, 'status', m.status, 'leader', p.id = cp.leader_id, 'losses', m.losses)
                    order by (p.id = cp.leader_id) desc, m.invited_at) from campaign_members m join profiles p on p.id = m.user_id where m.campaign_id = cp.id and m.status <> 'declined') members
    from campaigns cp join castles c on c.id = cp.castle_id join profiles ld on ld.id = cp.leader_id
    where exists (select 1 from campaign_members m where m.campaign_id = cp.id and m.user_id = auth.uid() and m.status <> 'declined')
      and (cp.status = 'gathering' or cp.resolved_at > now() - interval '2 days')) x;
  return r;
end $$;

create or replace function campaign_rules() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('cost', gs('camp_cost'), 'move', gs('attack_cost'), 'hours', gs('camp_hours'), 'max', gs('camp_max'),
    'penalty', gs('camp_penalty'), 'cooldown', gs('camp_cooldown_days'), 'min_days', gs('camp_min_days'),
    'castles', (select json_agg(castle_id) from campaigns where status = 'gathering')) $$;

grant execute on function declare_campaign(int), invite_to_campaign(bigint, uuid), respond_campaign(bigint, boolean), my_campaigns(), campaign_rules(), in_campaign(uuid) to authenticated;
revoke execute on function resolve_campaigns(), maester_letter(uuid, text) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.attack_castle(p_castle integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare rg text; d json;
begin
  perform assert_open(true);
  if in_campaign(auth.uid()) then raise exception 'جيشك محشود في حملة، فلا يتحرك حتى تنتهي'; end if;
  select region into rg from castles where id = p_castle;
  d := active_decree();
  if d is not null and d->>'kind' = 'truce' and d->>'region' = rg then
    raise exception 'هدنة الملك سارية على قلاع %، فلا هجوم حتى تنتهي', rg;
  end if;
  return attack_castle_core(p_castle);
end $function$;

CREATE OR REPLACE FUNCTION public.attack_player(p_target uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; tgt profiles; a bigint; d bigint; ar numeric; dr numeric; ratio numeric;
        won boolean; loot bigint := 0; al jsonb; dl jsonb; cost bigint := gs('attack_cost'); bid bigint;
        tr player_resources; lw int := 0; li int := 0; lg int := 0; lh int := 0; lres jsonb;
begin
  perform assert_open(true);
  if in_campaign(auth.uid()) then raise exception 'جيشك محشود في حملة، فلا يتحرك حتى تنتهي'; end if;
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into tgt from profiles where id = p_target for update;
  if not found or tgt.is_admin then raise exception 'لا يمكن مهاجمة هذا الهدف'; end if;
  if tgt.id = me.id then raise exception 'لا يمكنك مهاجمة نفسك'; end if;
  if tgt.family_code = me.family_code then raise exception 'لا يمكنك مهاجمة أحد أفراد عائلتك'; end if;
  if tgt.created_at > now() - make_interval(days => gs('protect_days')::int) then raise exception 'هذا اللاعب جديد ومحمي لمدة % أيام', gs('protect_days')::int; end if;
  if (select count(*) from battles where attacker_id = me.id and created_at > now() - interval '1 day') >= gs('attacks_per_day') then
    raise exception 'وصلت إلى الحد اليومي: % هجمات في اليوم', gs('attacks_per_day')::int;
  end if;
  if exists (select 1 from battles where attacker_id = me.id and defender_id = tgt.id and created_at > now() - interval '1 day') then
    raise exception 'هاجمت هذا اللاعب خلال آخر 24 ساعة';
  end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف % نجمة، وخزينتك لا تكفي', cost; end if;

  select (army_power(me.id)).atk into a;
  select (army_power(tgt.id)).def into d;
  if a = 0 then raise exception 'ليس لديك جيش'; end if;

  update profiles set treasury_stars = treasury_stars - cost where id = me.id;

  ar := a * (0.85 + random() * 0.30);
  dr := d * (0.85 + random() * 0.30);
  won := ar > dr;
  ratio := least(ar, dr) / greatest(ar, dr, 1);

  if won then
    loot := floor(tgt.treasury_stars * gs('loot_pct') / 100);
    update profiles set treasury_stars = treasury_stars - loot where id = tgt.id;
    update profiles set treasury_stars = treasury_stars + loot where id = me.id;
    select * into tr from player_resources where user_id = tgt.id for update;
    if found then
      lw := floor(tr.wood * 0.10); li := floor(tr.iron * 0.10); lg := floor(tr.grain * 0.10); lh := floor(tr.horses * 0.10);
      if lw + li + lg + lh > 0 then
        perform add_resources(tgt.id, -lw, -li, -lg, -lh);
        perform add_resources(me.id, lw, li, lg, lh);
        lres := jsonb_build_object('wood', lw, 'iron', li, 'grain', lg, 'horses', lh);
      end if;
    end if;
    al := apply_losses(me.id, 0.15 * ratio);
    dl := apply_losses(tgt.id, 0.15 + 0.15 * ratio);
  else
    al := apply_losses(me.id, 0.15 + 0.15 * ratio);
    dl := apply_losses(tgt.id, 0.15 * ratio);
  end if;

  insert into battles (attacker_id, defender_id, attacker_name, defender_name, attacker_won,
                       attack_power, defense_power, loot_stars, attacker_losses, defender_losses, loot_res)
  values (me.id, tgt.id, me.username, tgt.username, won, round(ar), round(dr), loot, al, dl, lres)
  returning id into bid;

  return json_build_object('id', bid, 'won', won, 'loot', loot, 'loot_res', lres, 'attacker_losses', al, 'defender_losses', dl,
                           'attack', round(ar), 'defense', round(dr));
end $function$;

CREATE OR REPLACE FUNCTION public.auto_events()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare s record; m record; w record; rg text;
begin
  if auth.uid() is null then return; end if;
  perform crown_court(false);
  perform resolve_watch_call();
  perform resolve_threats();
  perform resolve_decrees();
  perform resolve_campaigns();
  select * into s from next_sale_slot();
  if s.slot is not null and now() >= s.starts and not winter_active() then
    perform do_launch_sale(s.slot, s.pct, s.days, s.ends, null);
  end if;
  select * into m from next_merchant_week();
  if now() >= m.starts then perform do_launch_merchant(m.week, m.ends); end if;
  select * into w from next_watch_cycle();
  if now() >= w.starts then perform do_launch_watch(w.month, w.ends); end if;
  for rg in select region from threat_schedule where next_at <= now() for update skip locked loop
    perform start_threat(rg);
  end loop;
end $function$;

select 'تم' as "الحملة المشتركة";
