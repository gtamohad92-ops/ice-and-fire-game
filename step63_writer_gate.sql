-- لا يُحسب إعجاب أو قراءة، ولا يشارك أحد في حملة، إلا من نشر مقالاً بلغ الحد الأدنى للكلمات
create or replace function is_writer(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from articles where author_id = p_id and status = 'approved' and word_count >= gs('min_words')) $$;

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
  update profiles set treasury_stars = treasury_stars + gs('like_reward'), influence = influence + gs('like_influence') where id = a.author_id;

  insert into player_resources (user_id) values (a.author_id) on conflict (user_id) do nothing;
  update player_resources set like_counter = like_counter + 1 where user_id = a.author_id returning like_counter into cnt;
  if cnt % 5 = 0 then perform add_resources(a.author_id, 0, 1, 1, 0); end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.declare_campaign(p_castle integer)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if u.family_code = c.owner_family then raise exception 'لا يُدعى أحد من العائلة التي تملك القلعة'; end if;
  if u.created_at > now() - make_interval(days => gs('camp_min_days')::int) then
    raise exception 'لا ينضم إلى الحملات إلا من مضى على تسجيله % أيام', gs('camp_min_days')::int; end if;
  if not is_writer(u.id) then raise exception 'لا يُدعى إلى الحملات إلا من نشر مقالاً لا يقل عن % كلمة', gs('min_words')::int; end if;
  if exists (select 1 from campaign_members where campaign_id = cp.id and user_id = u.id and status <> 'declined') then raise exception 'سبقت دعوته'; end if;
  select count(*) into n from campaign_members where campaign_id = cp.id and status <> 'declined';
  if n >= gs('camp_max') then raise exception 'اكتمل عدد الحملة: % أعضاء', gs('camp_max')::int; end if;
  insert into campaign_members (campaign_id, user_id) values (cp.id, u.id)
    on conflict (campaign_id, user_id) do update set status = 'invited', invited_at = now();
  perform maester_letter(u.id, case when u.gender = 'f' then 'سيدتي' else 'سيدي' end || '، ' || case when me.gender = 'f' then 'تدعوك ' else 'يدعوك ' end || me.username
    || ' إلى حملة مشتركة على ' || c.name_ar || '. وقرارك في صفحة القلاع.');
end $function$;

CREATE OR REPLACE FUNCTION public.respond_campaign(p_campaign bigint, p_accept boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare cp campaigns; me profiles; cost bigint := gs('attack_cost');
begin
  perform assert_open(true);
  select * into cp from campaigns where id = p_campaign for update;
  if not found or not exists (select 1 from campaign_members where campaign_id = cp.id and user_id = auth.uid() and status = 'invited') then
    raise exception 'لا دعوة قائمة'; end if;
  if not p_accept then update campaign_members set status = 'declined' where campaign_id = cp.id and user_id = auth.uid(); return; end if;
  if cp.status <> 'gathering' or cp.strikes_at <= now() then raise exception 'انتهى وقت الحشد'; end if;
  select * into me from profiles where id = auth.uid() for update;
  if not is_writer(me.id) then raise exception 'لا يشارك في الحملات إلا من نشر مقالاً لا يقل عن % كلمة', gs('min_words')::int; end if;
  if in_campaign(me.id) then raise exception 'أنت في حملة قائمة'; end if;
  if (army_power(me.id)).atk = 0 then raise exception 'ليس لديك جيش'; end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف % نجمة، وخزينتك لا تكفي', cost; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  update campaign_members set status = 'joined', joined_at = now() where campaign_id = cp.id and user_id = me.id;
end $function$;

select 'تم' as "شرط الكاتب";
create or replace function campaign_rules() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('cost', gs('camp_cost'), 'move', gs('attack_cost'), 'hours', gs('camp_hours'), 'max', gs('camp_max'),
    'penalty', gs('camp_penalty'), 'cooldown', gs('camp_cooldown_days'), 'min_days', gs('camp_min_days'), 'min_words', gs('min_words'),
    'castles', (select json_agg(castle_id) from campaigns where status = 'gathering')) $$;
