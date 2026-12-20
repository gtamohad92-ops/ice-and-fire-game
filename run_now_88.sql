-- ===== حملة التحالف =====
alter table campaigns add column if not exists alliance boolean not null default false;
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('acamp_cost', 196, 'ثمن إعلان حملة التحالف (نجوم)', 'war', 40, 0, 5000),
  ('acamp_move', 28, 'ثمن تحريك الجيش في حملة التحالف (نجوم)', 'war', 41, 0, 1000),
  ('acamp_max', 5, 'أقصى عدد في حملة التحالف', 'war', 42, 2, 10)
on conflict (key) do nothing;

CREATE OR REPLACE FUNCTION public.resolve_campaigns()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    eff := case when cp.alliance then 1 else greatest(0.1, 1 - gs('camp_penalty') / 100.0 * (n - 1)) end;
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
      perform inf_tag(case when won then 'camp_win' else 'camp_loss' end, c.name_ar);
      perform inf_tag(case when won then 'camp_win' else 'camp_loss' end, c.name_ar);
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
      perform inf_tag(case when won then 'castle_lost' else 'camp_hold' end, c.name_ar);
      perform inf_tag(case when won then 'castle_lost' else 'camp_hold' end, c.name_ar);
      if won then perform add_influence(h.id, -gs('inf_castle_lost')::bigint); else perform add_influence(h.id, gs('camp_inf_hold')::bigint); end if;
    end if;
    if won then
      update castles set holder_id = null where holder_id = ld.id and id <> c.id;
      update castles set owner_family = cp.family_code, holder_id = ld.id, captured_at = now() where id = c.id;
      insert into news (body, kind) values ('سقطت ' || c.name_ar || ' بيد ' || case when cp.alliance then 'حملة تحالف «' || alliance_name(cp.family_code) || '» بقيادة ' else 'حملة يقودها ' end || ld.username, 'castle');
    else
      insert into news (body, kind) values (label || ' صدّ ' || case when cp.alliance then 'حملة تحالف «' || alliance_name(cp.family_code) || '»' else 'حملة ' || ld.username end || ' على ' || c.name_ar, 'castle');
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
        || case when won then 'سقطت ' || c.name_ar || ' بيد ' || case when cp.alliance then 'حملة تحالف «' || alliance_name(cp.family_code) || '» بقيادة ' else 'حملة يقودها ' end || ld.username || '.'
                else 'صمدت ' || c.name_ar || ' أمام حملة يقودها ' || ld.username || '، وتراجعت جيوشهم.' end);
    end if;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.invite_to_campaign(p_campaign bigint, p_user uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if cp.alliance and u.family_code is distinct from cp.family_code then raise exception 'لا يُدعى إلى حملة التحالف إلا أبناء العائلة'; end if;
  if u.family_code = c.owner_family then raise exception 'لا يُدعى أحد من العائلة التي تملك القلعة'; end if;
  if u.created_at > now() - make_interval(days => gs('camp_min_days')::int) then
    raise exception 'لا ينضم إلى الحملات إلا من مضى على تسجيله % أيام', gs('camp_min_days')::int; end if;
  if not is_writer(u.id) then raise exception 'لا يُدعى إلى الحملات إلا من نشر مقالاً لا يقل عن % كلمة', gs('min_words')::int; end if;
  if exists (select 1 from campaign_members where campaign_id = cp.id and user_id = u.id and status <> 'declined') then raise exception 'سبقت دعوته'; end if;
  select count(*) into n from campaign_members where campaign_id = cp.id and status <> 'declined';
  if n >= (case when cp.alliance then gs('acamp_max') else gs('camp_max') end) then raise exception 'اكتمل عدد الحملة: % أعضاء', (case when cp.alliance then gs('acamp_max') else gs('camp_max') end)::int; end if;
  insert into campaign_members (campaign_id, user_id) values (cp.id, u.id)
    on conflict (campaign_id, user_id) do update set status = 'invited', invited_at = now();
  perform maester_letter(u.id, case when u.gender = 'f' then 'سيدتي' else 'سيدي' end || '، ' || case when me.gender = 'f' then 'تدعوك ' else 'يدعوك ' end || me.username
    || ' إلى ' || case when cp.alliance then 'حملة تحالف «' || alliance_name(cp.family_code) || '»' else 'حملة مشتركة' end || ' على ' || c.name_ar || '. وقرارك في صفحة القلاع.');
end $function$;

CREATE OR REPLACE FUNCTION public.respond_campaign(p_campaign bigint, p_accept boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare cp campaigns; me profiles; cost bigint;
begin
  perform assert_open(true);
  select * into cp from campaigns where id = p_campaign for update;
  if not found or not exists (select 1 from campaign_members where campaign_id = cp.id and user_id = auth.uid() and status = 'invited') then
    raise exception 'لا دعوة قائمة'; end if;
  if not p_accept then update campaign_members set status = 'declined' where campaign_id = cp.id and user_id = auth.uid(); return; end if;
  if cp.status <> 'gathering' or cp.strikes_at <= now() then raise exception 'انتهى وقت الحشد'; end if;
  cost := case when cp.alliance then gs('acamp_move') else gs('attack_cost') end;
  select * into me from profiles where id = auth.uid() for update;
  if not is_writer(me.id) then raise exception 'لا يشارك في الحملات إلا من نشر مقالاً لا يقل عن % كلمة', gs('min_words')::int; end if;
  if in_campaign(me.id) then raise exception 'أنت في حملة قائمة'; end if;
  if (army_power(me.id)).atk = 0 then raise exception 'ليس لديك جيش'; end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف % نجمة، وخزينتك لا تكفي', cost; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  update campaign_members set status = 'joined', joined_at = now() where campaign_id = cp.id and user_id = me.id;
end $function$;

CREATE OR REPLACE FUNCTION public.my_campaigns()
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r json;
begin
  if auth.uid() is null then return '[]'::json; end if;
  perform resolve_campaigns();
  select coalesce(json_agg(x order by x.created_at desc), '[]'::json) into r from (
    select cp.id, cp.status, cp.created_at, cp.strikes_at, cp.resolved_at, cp.attack, cp.defense, cp.note,
           cp.leader_id = auth.uid() leader, c.id castle_id, c.name_ar castle, c.region, c.owner_family,
           (select name_ar from families where code = c.owner_family) owner_name,
           ld.username leader_name, cp.family_code, cp.alliance, case when cp.alliance then alliance_name(cp.family_code) end alliance_name,
           (select status from campaign_members where campaign_id = cp.id and user_id = auth.uid()) my_status,
           (select json_agg(json_build_object('id', p.id, 'name', p.username, 'family', p.family_code, 'status', m.status, 'leader', p.id = cp.leader_id, 'losses', m.losses)
                    order by (p.id = cp.leader_id) desc, m.invited_at) from campaign_members m join profiles p on p.id = m.user_id where m.campaign_id = cp.id and m.status <> 'declined') members
    from campaigns cp join castles c on c.id = cp.castle_id join profiles ld on ld.id = cp.leader_id
    where exists (select 1 from campaign_members m where m.campaign_id = cp.id and m.user_id = auth.uid() and m.status <> 'declined')
      and (cp.status = 'gathering' or cp.resolved_at > now() - interval '2 days')) x;
  return r;
end $function$;

CREATE OR REPLACE FUNCTION public.campaign_rules()
 RETURNS json
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select json_build_object('cost', gs('camp_cost'), 'move', gs('attack_cost'), 'hours', gs('camp_hours'), 'max', gs('camp_max'),
    'penalty', gs('camp_penalty'), 'cooldown', gs('camp_cooldown_days'), 'min_days', gs('camp_min_days'), 'min_words', gs('min_words'),
    'acost', gs('acamp_cost'), 'amove', gs('acamp_move'), 'amax', gs('acamp_max'),
    'castles', (select json_agg(castle_id) from campaigns where status = 'gathering')) $function$;

CREATE OR REPLACE FUNCTION public.declare_alliance_campaign(p_castle integer)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; c castles; d json; cost bigint := gs('acamp_cost') + gs('acamp_move'); cid bigint; owner_name text;
begin
  perform assert_open(true);
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if family_head_id(me.family_code) is distinct from me.id then raise exception 'لا يقود حملة التحالف إلا سيد العائلة'; end if;
  if not exists (select 1 from family_alliances where family_code = me.family_code) then raise exception 'لم يُفتتح تحالف العائلة'; end if;
  if c.owner_family = me.family_code then raise exception 'هذه القلعة لعائلتك'; end if;
  if me.created_at > now() - make_interval(days => gs('camp_min_days')::int) then
    raise exception 'لا يقود حملة إلا من مضى على تسجيله % أيام', gs('camp_min_days')::int; end if;
  if not is_writer(me.id) then raise exception 'لا يشارك في الحملات إلا من نشر مقالاً لا يقل عن % كلمة', gs('min_words')::int; end if;
  d := active_decree();
  if d is not null and d->>'kind' = 'truce' and d->>'region' = c.region then raise exception 'هدنة الملك سارية على قلاع %، فلا حملات حتى تنتهي', c.region; end if;
  if (select count(*) from castles where owner_family = me.family_code) >= family_castle_cap(me.family_code) then
    raise exception 'بلغت عائلتك حدّها من القلاع الآن'; end if;
  if in_campaign(me.id) then raise exception 'أنت في حملة قائمة'; end if;
  if exists (select 1 from campaigns where castle_id = c.id and status = 'gathering') then raise exception 'تُحشد على هذه القلعة حملة أخرى الآن'; end if;
  if exists (select 1 from campaigns where leader_id = me.id and created_at > now() - make_interval(days => gs('camp_cooldown_days')::int)) then
    raise exception 'لا تقود أكثر من حملة كل % أيام', gs('camp_cooldown_days')::int; end if;
  if (army_power(me.id)).atk = 0 then raise exception 'ليس لديك جيش'; end if;
  if me.treasury_stars < cost then raise exception 'إعلان حملة التحالف وتحريك جيشك يكلفان % نجمة، وخزينتك لا تكفي', cost; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  insert into campaigns (castle_id, leader_id, family_code, strikes_at, alliance)
    values (c.id, me.id, me.family_code, now() + make_interval(hours => gs('camp_hours')::int), true) returning id into cid;
  insert into campaign_members (campaign_id, user_id, status, joined_at) values (cid, me.id, 'joined', now());
  select name_ar into owner_name from families where code = c.owner_family;
  if c.holder_id is not null then
    perform maester_letter(c.holder_id, case when (select gender from profiles where id = c.holder_id) = 'f' then 'سيدتي' else 'سيدي' end
      || '، تُحشد الجيوش على ' || c.name_ar || ' في حملة تحالف «' || alliance_name(me.family_code) || '» بقيادة ' || me.username || '، وتزحف إليها بعد ' || gs('camp_hours')::int || ' ساعات.');
  end if;
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, null,
    case when me.gender = 'f' then 'أعلنت ' else 'أعلن ' end || me.username || ' حملة التحالف على ' || c.name_ar || '، وتزحف بعد ' || gs('camp_hours')::int || ' ساعات.');
  return cid;
end $function$;


-- قوة العائلة في صفحة التحالف
create or replace function alliance_power() returns json
language plpgsql stable security definer set search_path = public as $$
declare fam text := (select family_code from profiles where id = auth.uid());
begin
  if fam is null then return null; end if;
  return (select json_build_object('atk', coalesce(sum((army_power(p.id)).atk), 0), 'def', coalesce(sum((army_power(p.id)).def), 0),
      'castles', (select count(*) from castles where owner_family = fam),
      'camp', (select json_build_object('id', cp.id, 'castle', c.name_ar, 'strikes_at', cp.strikes_at) from campaigns cp join castles c on c.id = cp.castle_id
               where cp.family_code = fam and cp.alliance and cp.status = 'gathering' order by cp.id desc limit 1))
    from profiles p where p.family_code = fam and not p.is_admin and not p.banned);
end $$;
grant execute on function declare_alliance_campaign(integer), alliance_power() to authenticated;
select 'تم' as "حملة التحالف";
