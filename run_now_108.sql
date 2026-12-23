-- ===== التحالف الجديد: أعضاء يختارهم السيد (6 على الأقل)، تبرع بالموارد، ومكافآت المقالات =====
create table if not exists alliance_members (
  user_id uuid primary key references profiles(id) on delete cascade,
  family_code text not null,
  added_at timestamptz not null default now());
create index if not exists alliance_members_fam on alliance_members (family_code);
alter table alliance_members enable row level security;
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('alliance_min_members', 6, 'أقل عدد لأعضاء التحالف (مع السيد)', 'families', 92, 2, 40)
on conflict (key) do nothing;

-- أعضاء التحالفات المفتوحة قبل هذا التحديث: كل أفراد العائلة النشطين
insert into alliance_members (user_id, family_code)
  select p.id, p.family_code from profiles p join family_alliances a on a.family_code = p.family_code
  where not p.is_admin and not p.banned on conflict do nothing;

create or replace function in_alliance(p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from alliance_members m join profiles p on p.id = m.user_id and p.family_code = m.family_code
                 join family_alliances a on a.family_code = m.family_code where m.user_id = p_user) $$;

drop function if exists alliance_open();
create or replace function alliance_open(p_members uuid[]) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; n int;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if family_head_id(me.family_code) is distinct from me.id then raise exception 'لا يفتتح التحالف إلا سيد العائلة'; end if;
  if exists (select 1 from family_alliances where family_code = me.family_code) then raise exception 'التحالف مفتوح من قبل'; end if;
  if not exists (select 1 from castles where home_family = me.family_code and owner_family = me.family_code) then
    raise exception 'لا يُفتتح التحالف إلا والعائلة تملك مقرها الرئيسي'; end if;
  select count(distinct p.id) into n from profiles p where p.id = any(coalesce(p_members, '{}')) and p.id <> me.id
    and p.family_code = me.family_code and not p.is_admin and not p.banned;
  if n + 1 < gs('alliance_min_members') then raise exception 'اختر % من أبناء العائلة على الأقل', (gs('alliance_min_members') - 1)::int; end if;
  delete from alliance_members where family_code = me.family_code;
  insert into family_alliances (family_code, opened_by) values (me.family_code, me.id);
  insert into alliance_members (user_id, family_code) values (me.id, me.family_code) on conflict (user_id) do update set family_code = excluded.family_code, added_at = now();
  insert into alliance_members (user_id, family_code)
    select p.id, p.family_code from profiles p where p.id = any(p_members) and p.id <> me.id and p.family_code = me.family_code and not p.is_admin and not p.banned
    on conflict (user_id) do update set family_code = excluded.family_code, added_at = now();
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, null,
    case when me.gender = 'f' then 'افتتحت ' else 'افتتح ' end || me.username || ' تحالف «' || alliance_name(me.family_code) || '».');
end $$;

create or replace function alliance_add(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; u profiles;
begin
  select * into me from profiles where id = auth.uid();
  if family_head_id(me.family_code) is distinct from me.id then raise exception 'لا يضيف الأعضاء إلا سيد العائلة'; end if;
  if not exists (select 1 from family_alliances where family_code = me.family_code) then raise exception 'لم يُفتتح التحالف بعد'; end if;
  select * into u from profiles where id = p_user;
  if not found or u.family_code is distinct from me.family_code or u.is_admin or u.banned then raise exception 'لا يُضاف إلى التحالف إلا أبناء العائلة'; end if;
  if in_alliance(u.id) then raise exception 'هو عضو في التحالف من قبل'; end if;
  insert into alliance_members (user_id, family_code) values (u.id, u.family_code) on conflict (user_id) do update set family_code = excluded.family_code, added_at = now();
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, null,
    case when me.gender = 'f' then 'ضمّت ' else 'ضمّ ' end || me.username || ' ' || u.username || ' إلى التحالف.');
  perform maester_letter(u.id, 'ضُمِم' || case when u.gender = 'f' then 'تِ' else 'تَ' end || ' إلى تحالف «' || alliance_name(u.family_code) || '»، فصار لك مقعد في مجلس أبناء العائلة ومحادثتهم.');
end $$;

create or replace function alliance_remove(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; u profiles; n int;
begin
  select * into me from profiles where id = auth.uid();
  if family_head_id(me.family_code) is distinct from me.id then raise exception 'لا يُخرج الأعضاء إلا سيد العائلة'; end if;
  if p_user = me.id then raise exception 'لا يخرج السيد من تحالفه'; end if;
  select * into u from profiles where id = p_user;
  if not found or not exists (select 1 from alliance_members where user_id = p_user and family_code = me.family_code) then raise exception 'ليس عضواً في التحالف'; end if;
  select count(*) into n from alliance_members m join profiles p on p.id = m.user_id where m.family_code = me.family_code and p.family_code = m.family_code and not p.banned;
  if n - 1 < gs('alliance_min_members') then raise exception 'لا يقل التحالف عن % أعضاء', gs('alliance_min_members')::int; end if;
  delete from alliance_members where user_id = p_user;
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, null, 'خرج ' || u.username || ' من التحالف.');
end $$;

-- التبرع بالموارد بين أعضاء التحالف
create or replace function alliance_give(p_to uuid, p_wood int, p_iron int, p_grain int, p_horses int) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; u profiles; r player_resources; w int := greatest(0, coalesce(p_wood,0)); i int := greatest(0, coalesce(p_iron,0));
        g int := greatest(0, coalesce(p_grain,0)); h int := greatest(0, coalesce(p_horses,0)); parts text[] := '{}';
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  if not in_alliance(me.id) then raise exception 'لست عضواً في التحالف'; end if;
  select * into u from profiles where id = p_to;
  if not found or u.id = me.id or u.family_code is distinct from me.family_code or not in_alliance(u.id) then raise exception 'لا تُرسل الموارد إلا لأعضاء التحالف'; end if;
  if w + i + g + h = 0 then raise exception 'اختر ما ترسله'; end if;
  insert into player_resources (user_id) values (me.id) on conflict (user_id) do nothing;
  select * into r from player_resources where user_id = me.id for update;
  if r.wood < w or r.iron < i or r.grain < g or r.horses < h then raise exception 'لا تملك هذا القدر من الموارد'; end if;
  update player_resources set wood = wood - w, iron = iron - i, grain = grain - g, horses = horses - h where user_id = me.id;
  perform add_resources(u.id, w, i, g, h);
  if w > 0 then parts := parts || (w || ' خشب'); end if;
  if i > 0 then parts := parts || (i || ' حديد'); end if;
  if g > 0 then parts := parts || (g || ' حبوب'); end if;
  if h > 0 then parts := parts || (h || ' خيل'); end if;
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, null,
    case when me.gender = 'f' then 'أرسلت ' else 'أرسل ' end || me.username || ' إلى ' || u.username || ': ' || array_to_string(parts, ' · '));
end $$;

create or replace function alliance_send(p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if me.banned then raise exception 'حسابك موقوف'; end if;
  if not in_alliance(me.id) then raise exception 'لست عضواً في تحالف عائلتك'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 1 or char_length(p_body) > 1000 then raise exception 'الرسالة من حرف إلى 1000 حرف'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p_body)) > 0) then raise exception 'في رسالتك كلمة غير لائقة'; end if;
  if (select count(*) from alliance_messages where user_id = me.id and created_at > now() - interval '1 hour') >= 60 then raise exception 'تمهّل قليلاً، كتبت رسائل كثيرة في ساعة واحدة'; end if;
  insert into alliance_messages (family_code, user_id, body) values (me.family_code, me.id, p_body);
end $$;

create or replace function alliance_unread() returns int
language sql stable security definer set search_path = public as $$
  select case when in_alliance(auth.uid()) then (select count(*)::int from alliance_messages m join profiles me on me.id = auth.uid()
  where m.family_code = me.family_code and m.user_id is distinct from me.id
    and m.id > coalesce((select last_id from alliance_reads where user_id = me.id and family_code = me.family_code), 0)
    and m.created_at >= coalesce((select added_at from alliance_members where user_id = me.id), now())) else 0 end $$;

CREATE OR REPLACE FUNCTION public.alliance_feed(p_family text DEFAULT NULL::text, p_before bigint DEFAULT NULL::bigint)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; fam text; hid uuid; r json; mx bigint;
begin
  select * into me from profiles where id = auth.uid();
  if not found then raise exception 'غير مسموح'; end if;
  fam := case when me.is_admin then p_family else me.family_code end;
  if fam is null then return '[]'::json; end if;
  if not me.is_admin and not in_alliance(me.id) then return '[]'::json; end if;
  hid := family_head_id(fam);
  select coalesce(json_agg(x order by x.id), '[]'::json), max(x.id) into r, mx from (
    select m.id, m.user_id, m.body, m.created_at, p.username name, p.gender, m.user_id = hid is_head
    from alliance_messages m left join profiles p on p.id = m.user_id
    where m.family_code = fam and (p_before is null or m.id < p_before) order by m.id desc limit 120) x;
  if not me.is_admin and mx is not null and p_before is null then
    insert into alliance_reads (user_id, family_code, last_id) values (me.id, fam, mx)
      on conflict (user_id, family_code) do update set last_id = greatest(alliance_reads.last_id, excluded.last_id);
  end if;
  return r;
end $function$;

CREATE OR REPLACE FUNCTION public.admin_alliances()
 RETURNS TABLE(family_code text, name text, family_name text, members bigint, messages bigint, last_at timestamp with time zone, opened_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select a.family_code, alliance_name(a.family_code), f.name_ar,
    (select count(*) from alliance_members m join profiles p on p.id = m.user_id where m.family_code = a.family_code and p.family_code = a.family_code and not p.banned),
    (select count(*) from alliance_messages m where m.family_code = a.family_code and m.user_id is not null),
    (select max(created_at) from alliance_messages m where m.family_code = a.family_code), a.opened_at
  from family_alliances a join families f on f.code = a.family_code order by 6 desc nulls last;
end $function$;

CREATE OR REPLACE FUNCTION public.alliance_collapse()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare nm text; r record; m uuid := maester_id(); conq text;
begin
  if old.home_family is not null and old.owner_family = old.home_family and new.owner_family is distinct from old.home_family
     and exists (select 1 from family_alliances where family_code = old.home_family) then
    nm := alliance_name(old.home_family);
    select name_ar into conq from families where code = new.owner_family;
    delete from family_alliances where family_code = old.home_family;
    delete from alliance_members where family_code = old.home_family;
    insert into alliance_messages (family_code, user_id, body) values (old.home_family, null, 'انهار تحالف «' || nm || '» بسقوط ' || old.name_ar || '.');
    for r in select id from profiles where family_code = old.home_family and not is_admin and not banned loop
      insert into direct_messages (from_id, to_id, body) values (m, r.id, '§fall:' || jsonb_build_object('family', old.home_family, 'name', nm, 'castle', old.name_ar, 'by', conq)::text);
    end loop;
  end if;
  return new;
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
  if cp.alliance and (u.family_code is distinct from cp.family_code or not in_alliance(u.id)) then raise exception 'لا يُدعى إلى حملة التحالف إلا أعضاء التحالف'; end if;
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

CREATE OR REPLACE FUNCTION public.declare_alliance_campaign(p_castle integer)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; c castles; d json; cost bigint; cid bigint; owner_name text;
begin
  perform assert_open(true);
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into c from castles where id = p_castle for update;
  cost := gs('acamp_cost') + gs('acamp_move') + gs('acamp_castle_tax') * (select count(*) from castles where owner_family = me.family_code);
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if family_head_id(me.family_code) is distinct from me.id then raise exception 'لا يقود حملة التحالف إلا سيد العائلة'; end if;
  if not in_alliance(me.id) then raise exception 'لم يُفتتح تحالف العائلة'; end if;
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


create or replace function my_alliance() returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; hid uuid; r json; mem boolean;
begin
  select * into me from profiles where id = auth.uid();
  if not found or me.is_admin or me.family_code is null then return null; end if;
  hid := family_head_id(me.family_code); mem := in_alliance(me.id);
  select json_build_object('family_code', me.family_code, 'family_name', (select name_ar from families where code = me.family_code),
    'name', alliance_name(me.family_code), 'min', gs('alliance_min_members'),
    'seat', (select name_ar from castles where home_family = me.family_code order by sort limit 1),
    'seat_owned', exists (select 1 from castles where home_family = me.family_code and owner_family = me.family_code),
    'opened', exists (select 1 from family_alliances where family_code = me.family_code),
    'member', mem, 'me', me.id,
    'head', (select json_build_object('id', p.id, 'name', p.username, 'gender', p.gender) from profiles p where p.id = hid),
    'am_head', hid = me.id,
    'members', (select count(*) from alliance_members m join profiles p on p.id = m.user_id where m.family_code = me.family_code and p.family_code = m.family_code and not p.banned),
    'castles', case when mem or hid = me.id then (select coalesce(json_agg(json_build_object('id', c.id, 'name', c.name_ar, 'seat', c.home_family = me.family_code, 'holder_id', c.holder_id,
                 'holder', (select username from profiles where id = c.holder_id)) order by (c.home_family = me.family_code) desc, c.sort), '[]'::json) from castles c where c.owner_family = me.family_code) end,
    'list', case when mem or hid = me.id then (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'gender', p.gender, 'head', p.id = hid,
                 'online', coalesce(p.last_seen, p.created_at) > now() - interval '5 minutes', 'seen', p.last_seen,
                 'castle', (select name_ar from castles where holder_id = p.id limit 1)) order by p.influence desc, p.created_at), '[]'::json)
             from alliance_members m join profiles p on p.id = m.user_id where m.family_code = me.family_code and p.family_code = m.family_code and not p.banned) end,
    'others', case when hid = me.id then (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'gender', p.gender) order by p.influence desc), '[]'::json)
             from profiles p where p.family_code = me.family_code and not p.is_admin and not p.banned and p.id <> me.id
               and not exists (select 1 from alliance_members m where m.user_id = p.id and m.family_code = me.family_code)) end
  ) into r;
  return r;
end $$;
grant execute on function alliance_open(uuid[]), alliance_add(uuid), alliance_remove(uuid), alliance_give(uuid, int, int, int, int), in_alliance(uuid) to authenticated;

-- ===== مكافآت الإعجاب والقراءة والتعليق وإشعارها لصاحب المقال =====
create table if not exists article_notifs (
  id bigserial primary key, user_id uuid not null references profiles(id) on delete cascade, article_id bigint not null,
  title text, kind text not null, actor text, reward jsonb not null default '{}', seen boolean not null default false,
  created_at timestamptz not null default now());
create index if not exists article_notifs_user on article_notifs (user_id, id desc);
alter table article_notifs enable row level security;
alter table article_comments add column if not exists rewarded boolean not null default false;
alter table articles add column if not exists rewarded_comments int not null default 0;
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('like_wood', 1, 'خشب الإعجاب للكاتب', 'articles', 40, 0, 50),
  ('comment_reward', 7, 'مكافأة التعليق للكاتب (نجوم)', 'articles', 41, 0, 500),
  ('comment_grain', 1, 'حبوب التعليق للكاتب', 'articles', 42, 0, 50),
  ('comment_influence', 2, 'نفوذ التعليق', 'articles', 43, 0, 50),
  ('max_rewarded_comments', 20, 'تعليقات تُكافأ لكل مقال', 'articles', 44, 0, 500)
on conflict (key) do nothing;

create or replace function my_article_notifs() returns table (id bigint, kind text, actor text, title text, article_id bigint, reward jsonb, seen boolean, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select n.id, n.kind, n.actor, n.title, n.article_id, n.reward, n.seen, n.created_at from article_notifs n where n.user_id = auth.uid() order by n.id desc limit 150 $$;
create or replace function article_notifs_unread() returns int language sql stable security definer set search_path = public as $$
  select count(*)::int from article_notifs where user_id = auth.uid() and not seen $$;
create or replace function mark_article_notifs() returns void language sql security definer set search_path = public as $$
  update article_notifs set seen = true where user_id = auth.uid() and not seen $$;
grant execute on function my_article_notifs(), article_notifs_unread(), mark_article_notifs() to authenticated;

-- تعليق واحد لكل لاعب على كل مقال (الردود على الردود مسموحة)
create or replace function comments_one_per_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.parent_id is null and exists (select 1 from article_comments c where c.article_id = new.article_id and c.author_id = new.author_id and c.parent_id is null) then
    raise exception 'لك تعليق واحد على كل مقال';
  end if;
  return new;
end $$;
drop trigger if exists trg_comments_one on article_comments;
create trigger trg_comments_one before insert on article_comments for each row execute function comments_one_per_user();

create or replace function comments_reward() returns trigger
language plpgsql security definer set search_path = public as $$
declare a articles; reader profiles; author profiles;
begin
  if new.parent_id is not null then return new; end if;
  select * into a from articles where id = new.article_id for update;
  if not found or a.status <> 'approved' or a.author_id = new.author_id or a.word_count < gs('min_words') or a.no_bonus then return new; end if;
  select * into reader from profiles where id = new.author_id;
  if reader.is_admin or not is_writer(reader.id) then return new; end if;
  select * into author from profiles where id = a.author_id;
  if reader.family_code is not distinct from author.family_code or a.rewarded_comments >= gs('max_rewarded_comments') then return new; end if;
  update article_comments set rewarded = true where id = new.id;
  update articles set rewarded_comments = rewarded_comments + 1, influence_total = influence_total + gs('comment_influence')::int where id = a.id;
  perform inf_tag('comment', a.title);
  update profiles set treasury_stars = treasury_stars + gs('comment_reward'), influence = influence + gs('comment_influence')::int where id = a.author_id;
  if gs('comment_grain') > 0 then perform add_resources(a.author_id, 0, 0, gs('comment_grain')::int, 0); end if;
  insert into article_notifs (user_id, article_id, title, kind, actor, reward)
    values (a.author_id, a.id, a.title, 'comment', reader.username, jsonb_build_object('stars', gs('comment_reward'), 'grain', gs('comment_grain')));
  return new;
end $$;
drop trigger if exists trg_comments_reward on article_comments;
create trigger trg_comments_reward after insert on article_comments for each row execute function comments_reward();

CREATE OR REPLACE FUNCTION public.likes_after_insert()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a articles; reader profiles; author profiles; recent int; cnt int;
begin
  select * into a from articles where id = new.article_id for update;
  if a.status <> 'approved' or a.word_count < gs('min_words') or a.no_bonus then return new; end if;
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
  update profiles set treasury_stars = treasury_stars + gs('like_reward'), influence = influence + gs('like_influence') where id = a.author_id;

  if gs('like_wood') > 0 then perform add_resources(a.author_id, gs('like_wood')::int, 0, 0, 0); end if;
  insert into article_notifs (user_id, article_id, title, kind, actor, reward)
    values (a.author_id, a.id, a.title, 'like', reader.username, jsonb_build_object('stars', gs('like_reward'), 'wood', gs('like_wood')));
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
  if a.word_count < gs('min_words') or a.no_bonus then return; end if;
  if not is_writer(reader.id) then return; end if;
  if reader.is_admin or reader.family_code is not distinct from author.family_code or a.rewarded_views >= gs('max_rewarded_reads') then return; end if;
  update article_views set rewarded = true where article_id = p_article and user_id = auth.uid();
  update articles set rewarded_views = rewarded_views + 1, like_reward_stars = like_reward_stars + gs('read_reward'),
                      influence_total = influence_total + 1 where id = p_article;
  perform inf_tag('read', a.title);
  update profiles set treasury_stars = treasury_stars + gs('read_reward'), influence = influence + 1 where id = a.author_id;
  insert into article_notifs (user_id, article_id, title, kind, actor, reward)
    values (a.author_id, a.id, a.title, 'read', reader.username, jsonb_build_object('stars', gs('read_reward')));
end $function$;

select 'تم' as "التحالف ومكافآت المقالات";
