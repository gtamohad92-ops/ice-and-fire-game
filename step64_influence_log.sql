-- سجل النفوذ: كل زيادة أو نقص في نفوذ اللاعب ومصدره
create table if not exists influence_log (
  id bigserial primary key, user_id uuid not null references profiles(id) on delete cascade,
  delta int not null, reason text not null default 'other', ref text, total bigint, created_at timestamptz not null default now());
create index if not exists influence_log_user on influence_log(user_id, created_at desc);
create index if not exists influence_log_time on influence_log(created_at desc);
alter table influence_log enable row level security;

create or replace function inf_tag(p_reason text, p_ref text default null) returns void
language sql as $$ select set_config('app.inf_reason', p_reason, true), set_config('app.inf_ref', coalesce(p_ref, ''), true) $$;

create or replace function log_influence() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.influence is distinct from old.influence and not new.is_admin then
    insert into influence_log (user_id, delta, reason, ref, total)
    values (new.id, new.influence - old.influence, coalesce(nullif(current_setting('app.inf_reason', true), ''), 'other'),
            nullif(current_setting('app.inf_ref', true), ''), new.influence);
  end if;
  return new;
end $$;
drop trigger if exists trg_log_influence on profiles;
create trigger trg_log_influence after update of influence on profiles for each row execute function log_influence();
delete from influence_log where false;

create or replace function admin_influence_log(p_user uuid default null, p_before bigint default null)
returns table(id bigint, user_id uuid, name text, family_code text, delta int, reason text, ref text, total bigint, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select l.id, l.user_id, p.username, p.family_code, l.delta, l.reason, l.ref, l.total, l.created_at
    from influence_log l join profiles p on p.id = l.user_id
    where (p_user is null or l.user_id = p_user) and (p_before is null or l.id < p_before)
    order by l.id desc limit 80;
end $$;

create or replace function admin_influence_summary(p_user uuid default null, p_days int default 7)
returns table(reason text, gained bigint, lost bigint, times bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select l.reason, coalesce(sum(l.delta) filter (where l.delta > 0), 0)::bigint, coalesce(-sum(l.delta) filter (where l.delta < 0), 0)::bigint, count(*)
    from influence_log l where (p_user is null or l.user_id = p_user) and l.created_at > now() - make_interval(days => p_days)
    group by l.reason order by 2 desc;
end $$;
grant execute on function admin_influence_log(uuid, bigint), admin_influence_summary(uuid, int) to authenticated;

CREATE OR REPLACE FUNCTION public.articles_after_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform inf_tag(case when new.topic_id is not null then 'topic' else 'article' end, new.title);
  perform inf_tag(case when new.topic_id is not null then 'topic' else 'article' end, new.title);
  if new.reward_stars > 0 or new.influence_total > 0 then
    update profiles set treasury_stars = treasury_stars + new.reward_stars,
                        influence = influence + new.influence_total
    where id = new.author_id;
  end if;
  if new.reward_stars > 0 then
    if new.topic_id is not null then perform add_resources(new.author_id, 6, 4, 6, 1);
    else perform add_resources(new.author_id, 3, 2, 3, 0); end if;
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.finish_view(p_article bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v article_views; a articles; reader profiles; author profiles;
begin
  if auth.uid() is null then return; end if;
  select * into v from article_views where article_id = p_article and user_id = auth.uid() for update;
  if not found or v.completed or v.started_at > now() - interval '30 seconds' then return; end if;
  select * into a from articles where id = p_article for update;
  if not found or a.status <> 'approved' or a.author_id = auth.uid() then return; end if;
  update article_views set completed = true where article_id = p_article and user_id = auth.uid();
  update articles set view_count = view_count + 1 where id = p_article;

  select * into reader from profiles where id = auth.uid();
  select * into author from profiles where id = a.author_id;
  if a.word_count < gs('min_words') then return; end if;
  if not is_writer(reader.id) then return; end if;
  if reader.is_admin or reader.family_code is not distinct from author.family_code or a.rewarded_views >= gs('max_rewarded_reads') then return; end if;
  update article_views set rewarded = true where article_id = p_article and user_id = auth.uid();
  update articles set rewarded_views = rewarded_views + 1, like_reward_stars = like_reward_stars + gs('read_reward'),
                      influence_total = influence_total + 1 where id = p_article;
  perform inf_tag('read', a.title);
  perform inf_tag('read', a.title);
  update profiles set treasury_stars = treasury_stars + gs('read_reward'), influence = influence + 1 where id = a.author_id;
end $function$;

CREATE OR REPLACE FUNCTION public.likes_after_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a articles; reader profiles; author profiles; recent int; cnt int;
begin
  select * into a from articles where id = new.article_id for update;
  if a.status <> 'approved' or a.word_count < gs('min_words') then return new; end if;
  select * into reader from profiles where id = new.user_id;
  if reader.is_admin then return new; end if;
  if not is_writer(reader.id) then return new; end if;  -- إعجاب المايستر تكريم بلا مكافأة
  select * into author from profiles where id = a.author_id;
  if reader.family_code is not distinct from author.family_code then return new; end if;
  if a.rewarded_likes >= gs('max_rewarded_likes') then return new; end if;
  select count(*) into recent from likes l join articles x on x.id = l.article_id
   where l.user_id = new.user_id and x.author_id = a.author_id and l.rewarded
     and l.created_at > now() - interval '7 days';
  if recent >= 3 then return new; end if;

  update likes set rewarded = true where article_id = new.article_id and user_id = new.user_id;
  update articles set rewarded_likes = rewarded_likes + 1, like_reward_stars = like_reward_stars + gs('like_reward'),
                      influence_total = influence_total + gs('like_influence') where id = a.id;
  perform inf_tag('like', a.title);
  perform inf_tag('like', a.title);
  update profiles set treasury_stars = treasury_stars + gs('like_reward'), influence = influence + gs('like_influence') where id = a.author_id;

  insert into player_resources (user_id) values (a.author_id) on conflict (user_id) do nothing;
  update player_resources set like_counter = like_counter + 1 where user_id = a.author_id returning like_counter into cnt;
  if cnt % 5 = 0 then perform add_resources(a.author_id, 0, 1, 1, 0); end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.award_best_article(p_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a articles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' or a.best_award then raise exception 'لا يمكن منح الجائزة لهذا المقال'; end if;
  update articles set best_award = true, influence_total = influence_total + 100 where id = p_id;
  perform inf_tag('best', a.title);
  perform inf_tag('best', a.title);
  update profiles set treasury_stars = treasury_stars + 2940, influence = influence + 100 where id = a.author_id;
end $function$;

CREATE OR REPLACE FUNCTION public.battles_influence()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.defender_name like '%(%)' or new.defender_id is null then return new; end if;  -- معارك القلاع تُحسب داخلها
  perform inf_tag('battle', null);
  perform inf_tag('battle', null);
  if new.attacker_won then
    perform add_influence(new.attacker_id, gs('inf_battle_win')::bigint); perform add_influence(new.defender_id, -gs('inf_battle_loss')::bigint);
  else
    perform add_influence(new.defender_id, gs('inf_battle_win')::bigint); perform add_influence(new.attacker_id, -gs('inf_battle_loss')::bigint);
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.attack_castle_core(p_castle integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; c castles; h profiles; a bigint; d bigint; ar numeric; dr numeric; ratio numeric;
        won boolean; loot bigint := 0; al jsonb; dl jsonb := '{}'::jsonb; cost bigint := gs('attack_cost');
        fam_castles int; owner_name text; defender_label text;
begin
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family = me.family_code then raise exception 'هذه القلعة لعائلتك'; end if;
  select count(*) into fam_castles from castles where owner_family = me.family_code;
  if fam_castles >= family_castle_cap(me.family_code) then raise exception 'بلغت عائلتك حدّها من القلاع الآن (%)، ويزيد الحد كلما كثر أفرادها', fam_castles; end if;
  if (select count(*) from battles where attacker_id = me.id and created_at > now() - interval '1 day') >= gs('attacks_per_day') then
    raise exception 'وصلت إلى الحد اليومي: % هجمات في اليوم', gs('attacks_per_day')::int;
  end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف % نجمة، وخزينتك لا تكفي', cost; end if;

  select (army_power(me.id)).atk into a;
  if a = 0 then raise exception 'ليس لديك جيش'; end if;
  select name_ar into owner_name from families where code = c.owner_family;

  if c.holder_id is not null and not lord_is_away(c.holder_id) then
    select * into h from profiles where id = c.holder_id for update;
    select (army_power(h.id)).def * 1.25 into d;
    defender_label := h.username;
  else
    d := castle_garrison();
    defender_label := 'حرس ' || coalesce(owner_name, c.name_ar) || case when c.holder_id is not null then ' (سيدها غائب)' else '' end;
  end if;

  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  ar := a * (0.85 + random() * 0.30);
  dr := d * (0.85 + random() * 0.30);
  won := ar > dr;
  ratio := least(ar, dr) / greatest(ar, dr, 1);

  if won then
    al := apply_losses(me.id, 0.15 * ratio);
    if h.id is not null then
      loot := floor(h.treasury_stars * gs('loot_pct') / 100);
      update profiles set treasury_stars = treasury_stars - loot where id = h.id;
      update profiles set treasury_stars = treasury_stars + loot where id = me.id;
      dl := apply_losses(h.id, 0.15 + 0.15 * ratio);
      perform inf_tag('castle_lost', c.name_ar);
      perform inf_tag('castle_lost', c.name_ar);
      perform add_influence(h.id, -gs('inf_castle_lost')::bigint);
    end if;
    update castles set holder_id = null where holder_id = me.id and id <> c.id;  -- ينتقل السيد إلى قلعته الجديدة
    update castles set owner_family = me.family_code, holder_id = me.id, captured_at = now() where id = c.id;
    perform inf_tag('castle_take', c.name_ar);
    perform inf_tag('castle_take', c.name_ar);
    perform add_influence(me.id, gs('inf_castle_take')::bigint);
    insert into news (body, kind) values (me.username || case when me.gender = 'f' then ' استولت على ' else ' استولى على ' end
      || c.name_ar || ' من ' || coalesce(owner_name, 'حاميتها'), 'castle');
  else
    al := apply_losses(me.id, 0.15 + 0.15 * ratio);
    perform inf_tag('castle_fail', c.name_ar);
    perform inf_tag('castle_fail', c.name_ar);
    perform add_influence(me.id, -gs('inf_castle_fail')::bigint);
    if h.id is not null then
      dl := apply_losses(h.id, 0.15 * ratio);
      perform inf_tag('castle_hold', c.name_ar);
      perform inf_tag('castle_hold', c.name_ar);
      perform add_influence(h.id, gs('inf_castle_hold')::bigint);
    end if;
    insert into news (body, kind) values (defender_label || ' صدّ هجوم ' || me.username || ' على ' || c.name_ar, 'castle');
  end if;

  if not won and exists (select 1 from castles where holder_id = me.id) and gs('lord_away_hours') > 0 then
    update profiles set lord_away_until = now() + make_interval(hours => gs('lord_away_hours')::int) where id = me.id;
  end if;
  insert into battles (attacker_id, defender_id, attacker_name, defender_name, attacker_won,
                       attack_power, defense_power, loot_stars, attacker_losses, defender_losses)
  values (me.id, h.id, me.username, defender_label || ' (' || c.name_ar || ')', won, round(ar), round(dr), loot, al, dl);

  return json_build_object('won', won, 'loot', loot, 'attack', round(ar), 'defense', round(dr),
                           'attacker_losses', al, 'defender_losses', dl, 'castle', c.name_ar);
end $function$;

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
end $function$;

CREATE OR REPLACE FUNCTION public.resolve_threats()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t threats; c record; s int; d bigint; pct int; r player_resources; l jsonb;
begin
  for t in select * from threats where status = 'warned' and strikes_at <= now() order by id for update skip locked loop
    for c in select cs.id, cs.name_ar, cs.holder_id from castles cs join profiles p on p.id = cs.holder_id
             where cs.region = t.region and not p.is_admin loop
      s := gs('threat_min')::int + floor(random() * (gs('threat_max') - gs('threat_min') + 1))::int;
      d := castle_defense(c.id);
      if d >= s then
        perform inf_tag('threat_win', c.name_ar);
        perform inf_tag('threat_win', c.name_ar);
        update profiles set influence = influence + gs('threat_influence') where id = c.holder_id;
        insert into threat_letters (threat_id, user_id, castle_name, region, kind, strength, defense, repelled)
          values (t.id, c.holder_id, c.name_ar, t.region, 'result', s, d, true);
      else
        pct := least(10, greatest(3, round(3 + 7 * (s - d)::numeric / s)))::int;
        select * into r from player_resources where user_id = c.holder_id for update;
        l := json_build_object('pct', pct,
          'wood', floor(coalesce(r.wood, 0) * pct / 100.0), 'iron', floor(coalesce(r.iron, 0) * pct / 100.0),
          'grain', floor(coalesce(r.grain, 0) * pct / 100.0), 'horses', floor(coalesce(r.horses, 0) * pct / 100.0))::jsonb;
        if r.user_id is not null then
          update player_resources set wood = wood - (l->>'wood')::int, iron = iron - (l->>'iron')::int,
            grain = grain - (l->>'grain')::int, horses = horses - (l->>'horses')::int where user_id = c.holder_id;
        end if;
        perform inf_tag('threat_loss', c.name_ar);
        perform inf_tag('threat_loss', c.name_ar);
        perform add_influence(c.holder_id, -gs('inf_threat_loss')::bigint);
        insert into threat_letters (threat_id, user_id, castle_name, region, kind, strength, defense, repelled, loss)
          values (t.id, c.holder_id, c.name_ar, t.region, 'result', s, d, false, l);
      end if;
    end loop;
    update threats set status = 'done', resolved_at = now() where id = t.id;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.resolve_watch_call()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c watch_calls; total int; topu uuid; topn text;
begin
  select * into c from watch_calls where status = 'open' and ends_at <= now() order by id limit 1 for update skip locked;
  if not found then return; end if;
  select coalesce(sum(points), 0) into total from watch_gifts where call_id = c.id;
  if total >= c.goal then
    select g.user_id, p.username into topu, topn from watch_gifts g join profiles p on p.id = g.user_id
      where g.call_id = c.id order by g.points desc limit 1;
    perform inf_tag('watch', null);
    perform inf_tag('watch', null);
    update profiles p set treasury_stars = treasury_stars + 49, influence = influence + 10
      from watch_gifts g where g.call_id = c.id and g.user_id = p.id and g.points > 0;
    update profiles set influence = influence + 30 where id = topu;
    update watch_calls set status = 'won', resolved_at = now(), top_user = topu, top_name = topn where id = c.id;
    insert into messages (title, body, sender) values ('شكر من حرس الليل',
      'إلى سادة الممالك السبع وسيداتها،' || chr(10) || chr(10) ||
      'بلغت عطاياكم ما يحتاجه الجدار، وصمد في وجه الشتاء. ولكل من أعان هدية من حرس الليل.' || chr(10) || chr(10) ||
      'ويحمل ' || coalesce(topn, '') || ' لقب «صديق حرس الليل» حتى النداء القادم، فقد كان أكثركم عطاءً.' || chr(10) || chr(10) ||
      'القائد الأعلى لحرس الليل', 'watch');
    insert into news (body, kind) values ('صمد الجدار بعطايا الممالك السبع، و' || coalesce(topn, '') || ' صديق حرس الليل', 'maester');
  else
    update watch_calls set status = 'lost', resolved_at = now() where id = c.id;
    insert into messages (title, body, sender) values ('سقط الجدار',
      'إلى سادة الممالك السبع وسيداتها،' || chr(10) || chr(10) ||
      'لم تبلغ عطاياكم ما يحتاجه الجدار، فعبر الهمج جنوباً، والبرد يزحف على الممالك السبع.' || chr(10) || chr(10) ||
      'لسبعة أيام تنقص مكافأة الدخول، وترتفع أسعار السوق، ولا تخفيضات من الخزانة الملكية.' || chr(10) || chr(10) ||
      'القائد الأعلى لحرس الليل', 'watch');
    insert into news (body, kind) values ('سقط الجدار، والشتاء يزحف جنوباً على الممالك السبع', 'maester');
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_edit_player(p_id uuid, p jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t profiles; fam families; fn text; uname text; mx int; c castles; ch text[] := '{}'; k text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into t from profiles where id = p_id for update;
  if not found or t.is_admin then raise exception 'اللاعب غير موجود'; end if;

  -- الاسم والجنس والعائلة
  fn := coalesce(nullif(trim(p->>'first_name'), ''), t.first_name);
  if fn !~ '^[ء-يa-zA-Z]{2,15}$' then raise exception 'الاسم الأول كلمة واحدة من 2 إلى 15 حرفاً'; end if;
  select * into fam from families where code = coalesce(nullif(p->>'family_code', ''), t.family_code);
  if not found then raise exception 'العائلة غير موجودة'; end if;
  if p ? 'gender' and p->>'gender' in ('m', 'f') and p->>'gender' <> coalesce(t.gender, '') then
    update profiles set gender = p->>'gender' where id = p_id; ch := ch || 'الجنس'::text;
  end if;
  if fn is distinct from t.first_name or fam.code is distinct from t.family_code then
    uname := full_player_name(fn, fam.name_ar);
    if exists (select 1 from profiles where lower(username) = lower(uname) and id <> p_id) then raise exception 'الاسم «%» مستخدم', uname; end if;
    if fam.code is distinct from t.family_code then
      update castles set holder_id = null where holder_id = p_id;
      select coalesce(max(member_no), 0) into mx from profiles where family_code = fam.code;
      update profiles set family_code = fam.code, member_no = mx + 1, login_code = fam.code || '_' || (mx + 1) where id = p_id;
      ch := ch || ('العائلة: ' || fam.name_ar);
    end if;
    update profiles set first_name = fn, username = uname where id = p_id;
    ch := ch || ('الاسم: ' || uname);
  end if;

  -- الخزينة والنفوذ (قيم نهائية)
  if p ? 'treasury' and (p->>'treasury')::bigint <> t.treasury_stars then
    update profiles set treasury_stars = greatest(0, (p->>'treasury')::bigint) where id = p_id; ch := ch || ('الخزينة: ' || (p->>'treasury') || ' نجمة');
  end if;
  if p ? 'influence' and (p->>'influence')::bigint <> t.influence then
    perform inf_tag('admin', null);
    perform inf_tag('admin', null);
    update profiles set influence = greatest(0, (p->>'influence')::bigint) where id = p_id; ch := ch || ('النفوذ: ' || (p->>'influence'));
  end if;

  -- الجيش
  if p ? 'army' then
    for k in select jsonb_object_keys(p->'army') loop
      if exists (select 1 from units where code = k) then
        insert into armies (user_id, unit, quantity) values (p_id, k, greatest(0, (p->'army'->>k)::int))
        on conflict (user_id, unit) do update set quantity = excluded.quantity;
      end if;
    end loop;
    ch := ch || 'الجيش'::text;
  end if;

  -- الموارد
  if p ? 'res' then
    insert into player_resources (user_id) values (p_id) on conflict (user_id) do nothing;
    update player_resources set wood = greatest(0, coalesce((p->'res'->>'wood')::int, wood)), iron = greatest(0, coalesce((p->'res'->>'iron')::int, iron)),
      grain = greatest(0, coalesce((p->'res'->>'grain')::int, grain)), horses = greatest(0, coalesce((p->'res'->>'horses')::int, horses)) where user_id = p_id;
    ch := ch || 'الموارد'::text;
  end if;

  -- القلعة: 0 = بلا قلعة
  if p ? 'castle' then
    if coalesce((p->>'castle')::int, 0) = 0 then
      if exists (select 1 from castles where holder_id = p_id) then update castles set holder_id = null where holder_id = p_id; ch := ch || 'سُحبت قلعته'::text; end if;
    elsif not exists (select 1 from castles where id = (p->>'castle')::int and holder_id = p_id) then
      select * into c from castles where id = (p->>'castle')::int for update;
      if not found then raise exception 'القلعة غير موجودة'; end if;
      update castles set holder_id = null where holder_id = p_id;
      select family_code into k from profiles where id = p_id;
      update castles set holder_id = p_id, owner_family = k, captured_at = now() where id = c.id;
      ch := ch || ('القلعة: ' || c.name_ar);
    end if;
  end if;

  select username into uname from profiles where id = p_id;
  if array_length(ch, 1) > 0 then
    insert into activity_log (user_id, user_name, kind, body) values (p_id, uname, 'admin', 'عدّل المايستر الأكبر: ' || array_to_string(ch, '، '));
  end if;
  return 'تم الحفظ';
end $function$;

CREATE OR REPLACE FUNCTION public.admin_set_influence(p_id uuid, p_value bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_value < 0 then raise exception 'النفوذ لا يكون سالباً'; end if;
  perform inf_tag('admin', null);
  perform inf_tag('admin', null);
  update profiles set influence = p_value where id = p_id and not is_admin;
  if not found then raise exception 'اللاعب غير موجود'; end if;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_update_player(p_id uuid, p_treasury_delta bigint, p_influence_delta bigint, p_army jsonb, p_banned boolean)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'auth'
AS $function$
declare t profiles; k text; v int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into t from public.profiles where id = p_id for update;
  if not found then raise exception 'اللاعب غير موجود'; end if;
  if t.is_admin then raise exception 'لا يمكن تعديل حساب المايستر'; end if;

  perform inf_tag('admin', null);
  update public.profiles set treasury_stars = greatest(0, treasury_stars + coalesce(p_treasury_delta, 0)),
                             influence = greatest(0, influence + coalesce(p_influence_delta, 0))
  where id = p_id;

  if p_army is not null then
    for k, v in select key, greatest(0, (value)::int) from jsonb_each_text(p_army) loop
      if exists (select 1 from public.units where code = k) then
        insert into public.armies (user_id, unit, quantity) values (p_id, k, v)
        on conflict (user_id, unit) do update set quantity = excluded.quantity;
      end if;
    end loop;
  end if;

  if p_banned is not null and p_banned <> t.banned then
    update public.profiles set banned = p_banned where id = p_id;
    if p_banned then
      -- قفل الحساب: كلمة مرور عشوائية لا يعرفها أحد، وإنهاء جلساته، وترك قلعته
      update auth.users set encrypted_password = crypt(gen_random_uuid()::text, gen_salt('bf')) where id = p_id;
      begin delete from auth.sessions where user_id = p_id; exception when others then null; end;
      begin delete from auth.refresh_tokens where user_id = p_id::text; exception when others then null; end;
      update public.castles set holder_id = null where holder_id = p_id;
      return 'تم إيقاف الحساب';
    else
      return 'رُفع الإيقاف. أعطِ اللاعب كلمة مرور مؤقتة ليدخل';
    end if;
  end if;
  return 'تم الحفظ';
end $function$;

CREATE OR REPLACE FUNCTION public.remove_article(p_id bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a articles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from articles where id = p_id for update;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  perform inf_tag('removed', a.title);
  update profiles set
    treasury_stars = greatest(0, treasury_stars - a.reward_stars - a.like_reward_stars - case when a.best_award then 2940 else 0 end),
    influence = greatest(0, influence - a.influence_total)
  where id = a.author_id;
  update articles set status = 'rejected' where id = p_id;
end $function$;

select 'تم' as "سجل النفوذ";
