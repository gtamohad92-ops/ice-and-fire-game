-- ===== من run_now_70.sql =====
-- هدايا المايستر: للاعب واحد أو للجميع، وتشمل النفوذ
create or replace function gift_apply(p_player uuid, st bigint, w int, i int, g int, h int, u jsonb, inf int) returns void
language plpgsql security definer set search_path = public as $$
declare k text;
begin
  if st > 0 then update profiles set treasury_stars = treasury_stars + st where id = p_player; end if;
  if w + i + g + h > 0 then perform add_resources(p_player, w, i, g, h); end if;
  for k in select jsonb_object_keys(coalesce(u, '{}'::jsonb)) loop
    insert into armies (user_id, unit, quantity) values (p_player, k, (u->>k)::int)
      on conflict (user_id, unit) do update set quantity = armies.quantity + (u->>k)::int;
  end loop;
  if inf > 0 then perform inf_tag('gift', null); update profiles set influence = influence + inf where id = p_player; end if;
end $$;
revoke execute on function gift_apply(uuid, bigint, int, int, int, int, jsonb, int) from public, anon, authenticated;

create or replace function gift_clean_units(p_units jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare u jsonb := '{}'::jsonb; k text; q int;
begin
  if p_units is null then return u; end if;
  for k in select jsonb_object_keys(p_units) loop
    q := greatest(0, coalesce((p_units->>k)::int, 0));
    if q > 0 and exists (select 1 from units where code = k) then u := u || jsonb_build_object(k, q); end if;
  end loop;
  return u;
end $$;

drop function if exists admin_gift(uuid, bigint, jsonb, jsonb, text);
create or replace function admin_gift(p_player uuid, p_stars bigint, p_res jsonb, p_units jsonb, p_note text default null, p_influence int default 0) returns void
language plpgsql security definer set search_path = public as $$
declare t profiles; w int := greatest(0, coalesce((p_res->>'wood')::int, 0)); i int := greatest(0, coalesce((p_res->>'iron')::int, 0));
        g int := greatest(0, coalesce((p_res->>'grain')::int, 0)); h int := greatest(0, coalesce((p_res->>'horses')::int, 0));
        st bigint := greatest(0, coalesce(p_stars, 0)); inf int := greatest(0, coalesce(p_influence, 0)); u jsonb := gift_clean_units(p_units); payload jsonb;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into t from profiles where id = p_player for update;
  if not found or t.is_admin then raise exception 'اللاعب غير موجود'; end if;
  if st = 0 and w + i + g + h = 0 and u = '{}'::jsonb and inf = 0 then raise exception 'حدّد ما تريد إرساله'; end if;
  perform gift_apply(p_player, st, w, i, g, h, u, inf);
  payload := jsonb_build_object('maester', true, 'stars', st, 'wood', w, 'iron', i, 'grain', g, 'horses', h, 'units', u, 'inf', inf, 'note', nullif(trim(coalesce(p_note, '')), ''));
  insert into direct_messages (from_id, to_id, body) values (maester_id(), p_player, '§gift:' || payload::text);
  perform log_act(p_player, 'admin', 'هدية من المايستر الأكبر: ' || payload::text);
end $$;

create or replace function admin_gift_all(p_stars bigint, p_res jsonb, p_units jsonb, p_influence int default 0, p_note text default null) returns int
language plpgsql security definer set search_path = public as $$
declare w int := greatest(0, coalesce((p_res->>'wood')::int, 0)); i int := greatest(0, coalesce((p_res->>'iron')::int, 0));
        g int := greatest(0, coalesce((p_res->>'grain')::int, 0)); h int := greatest(0, coalesce((p_res->>'horses')::int, 0));
        st bigint := greatest(0, coalesce(p_stars, 0)); inf int := greatest(0, coalesce(p_influence, 0)); u jsonb := gift_clean_units(p_units);
        payload text; r record; n int := 0; m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if st = 0 and w + i + g + h = 0 and u = '{}'::jsonb and inf = 0 then raise exception 'حدّد ما تريد إرساله'; end if;
  payload := '§gift:' || jsonb_build_object('maester', true, 'all', true, 'stars', st, 'wood', w, 'iron', i, 'grain', g, 'horses', h, 'units', u, 'inf', inf, 'note', nullif(trim(coalesce(p_note, '')), ''))::text;
  for r in select id from profiles where not is_admin and not banned loop
    perform gift_apply(r.id, st, w, i, g, h, u, inf);
    insert into direct_messages (from_id, to_id, body) values (m, r.id, payload);
    n := n + 1;
  end loop;
  perform log_act(null, 'admin', 'هدية لكل اللاعبين (' || n || '): ' || payload);
  return n;
end $$;

create or replace function admin_players_count() returns int
language sql stable security definer set search_path = public as $$ select case when is_admin() then (select count(*)::int from profiles where not is_admin and not banned) end $$;
grant execute on function admin_gift(uuid, bigint, jsonb, jsonb, text, int), admin_gift_all(bigint, jsonb, jsonb, int, text), admin_players_count() to authenticated;

-- ===== من run_now_73.sql =====
-- آراء القلعة: مكافأة لكل من يردّ على موضوع يطرحه المايستر، ومكافأة إضافية يمنحها المايستر لأي رد
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
 ('castle_reply_stars', 3, 'نجوم الرد على آراء القلعة', 'articles', 60, 0, 100000),
 ('castle_reply_inf', 1, 'نفوذ الرد على آراء القلعة', 'articles', 61, 0, 1000),
 ('castle_reply_wood', 2, 'خشب الرد على آراء القلعة', 'articles', 62, 0, 1000),
 ('castle_reply_iron', 2, 'حديد الرد على آراء القلعة', 'articles', 63, 0, 1000),
 ('castle_reply_grain', 2, 'حبوب الرد على آراء القلعة', 'articles', 64, 0, 1000)
on conflict (key) do nothing;

create table if not exists castle_reply_rewards (
  article_id bigint not null references articles(id) on delete cascade, user_id uuid not null references profiles(id) on delete cascade,
  comment_id bigint references article_comments(id) on delete set null, created_at timestamptz not null default now(), primary key (article_id, user_id));
alter table castle_reply_rewards enable row level security;
alter table article_comments add column if not exists bonus jsonb;

CREATE OR REPLACE FUNCTION public.add_comment(p_article bigint, p_body text, p_parent bigint DEFAULT NULL::bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; a articles; nid bigint; par article_comments; top bigint; rto uuid; rname text;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid();
  if not found then raise exception 'سجّل الدخول لترد'; end if;
  if me.banned then raise exception 'حسابك موقوف'; end if;
  select * into a from articles where id = p_article;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  if p_parent is not null then
    select * into par from article_comments where id = p_parent and article_id = p_article;
    if not found then raise exception 'الرد غير موجود'; end if;
    top := coalesce(par.parent_id, par.id); rto := par.author_id;
    select case when is_admin then 'المايستر الأكبر' else username end into rname from profiles where id = rto;
  end if;
  p_body := trim(p_body);
  if char_length(p_body) < 2 or char_length(p_body) > 1000 then raise exception 'الرد من حرفين إلى 1000 حرف'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p_body)) > 0) then
    raise exception 'الرد يحتوي على ألفاظ غير لائقة، عدّله ثم أرسله';
  end if;
  if not me.is_admin and (select count(*) from article_comments where author_id = me.id and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'أرسلت ردوداً كثيرة، انتظر قليلاً';
  end if;
  insert into article_comments (article_id, author_id, body, parent_id, reply_to_name) values (p_article, me.id, p_body, top, rname) returning id into nid;
  if rto is not null and rto <> me.id then
    insert into comment_notifs (user_id, comment_id, kind) values (rto, nid, 'reply') on conflict do nothing;
  end if;
  if a.author_id <> me.id and a.author_id is distinct from rto then
    insert into comment_notifs (user_id, comment_id, kind) values (a.author_id, nid, 'article') on conflict do nothing;
  end if;
  if a.category = 'castle' and not me.is_admin and exists (select 1 from profiles where id = a.author_id and is_admin) then
    insert into castle_reply_rewards (article_id, user_id, comment_id) values (a.id, me.id, nid) on conflict do nothing;
    if found then
      perform gift_apply(me.id, gs('castle_reply_stars')::bigint, gs('castle_reply_wood')::int, gs('castle_reply_iron')::int, gs('castle_reply_grain')::int, 0, '{}'::jsonb, 0);
      if gs('castle_reply_inf') > 0 then perform inf_tag('castle_reply', a.title); update profiles set influence = influence + gs('castle_reply_inf')::int where id = me.id; end if;
    end if;
  end if;
  perform log_act(me.id, 'article', 'ردّ على ' || case when rname is not null then rname || ' في ' else '' end || 'مقال «' || a.title || '»: ' || left(p_body, 80));
  return nid;
end $function$;

create or replace function castle_topic_info(p_article bigint) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('topic', true,
    'claimed', exists (select 1 from castle_reply_rewards r where r.article_id = a.id and r.user_id = auth.uid()),
    'stars', gs('castle_reply_stars'), 'inf', gs('castle_reply_inf'), 'wood', gs('castle_reply_wood'), 'iron', gs('castle_reply_iron'), 'grain', gs('castle_reply_grain'))
  from articles a join profiles p on p.id = a.author_id
  where a.id = p_article and a.category = 'castle' and p.is_admin $$;
grant execute on function castle_topic_info(bigint) to anon, authenticated;

drop function if exists article_comments_list(bigint);
create or replace function article_comments_list(p_article bigint)
returns table(id bigint, author_id uuid, name text, family_code text, is_admin boolean, body text, created_at timestamptz, edited_at timestamptz, parent_id bigint, reply_to_name text, bonus jsonb)
language sql stable security definer set search_path = public as $$
  select c.id, c.author_id, p.username, p.family_code, p.is_admin, c.body, c.created_at, c.edited_at, c.parent_id, c.reply_to_name, c.bonus
  from article_comments c join profiles p on p.id = c.author_id
  where c.article_id = p_article order by c.created_at, c.id limit 1000 $$;
grant execute on function article_comments_list(bigint) to anon, authenticated;

create or replace function admin_reward_comment(p_comment bigint, p_stars bigint, p_res jsonb, p_influence int default 0) returns void
language plpgsql security definer set search_path = public as $$
declare c article_comments; t text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into c from article_comments where id = p_comment for update;
  if not found then raise exception 'الرد غير موجود'; end if;
  select title into t from articles where id = c.article_id;
  perform admin_gift(c.author_id, p_stars, p_res, '{}'::jsonb, 'تقديراً لردّك على «' || t || '»', p_influence);
  update article_comments set bonus = coalesce(bonus, '{}'::jsonb) || jsonb_build_object('at', now(), 'n', coalesce((bonus->>'n')::int, 0) + 1) where id = c.id;
end $$;
grant execute on function admin_reward_comment(bigint, bigint, jsonb, int) to authenticated;

-- ===== من run_now_74.sql =====
-- عند نشر المايستر موضوعاً في «آراء القلعة» تصل رسالة إلى جميع اللاعبين، وتخفيض موارد الرد إلى 1
update game_settings set value = 1 where key in ('castle_reply_wood', 'castle_reply_iron', 'castle_reply_grain');

create or replace function castle_topic_letter() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.category = 'castle' and new.status = 'approved' and exists (select 1 from profiles where id = new.author_id and is_admin) then
    insert into messages (title, body) values ('آراء القلعة',
      'طرحتُ في «آراء القلعة» موضوعاً جديداً بعنوان «' || new.title || '».' || chr(10) || chr(10)
      || 'ويسعدني أن أقرأ آراءكم فيه، ولكل من يشارك برأيه مكافأة.' || chr(10) || chr(10)
      || 'تجدونه في صفحة المقالات.' || chr(10) || chr(10) || 'المايستر الأكبر');
  end if;
  return new;
end $$;
drop trigger if exists trg_castle_topic_letter on articles;
create trigger trg_castle_topic_letter after insert on articles for each row execute function castle_topic_letter();

-- ===== من run_now_75.sql =====
-- مدة لمواضيع «آراء القلعة»، يُغلق بعدها باب الردود
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
 ('castle_topic_hours', 72, 'مدة موضوع آراء القلعة (ساعات)', 'articles', 59, 1, 720)
on conflict (key) do nothing;

CREATE OR REPLACE FUNCTION public.add_comment(p_article bigint, p_body text, p_parent bigint DEFAULT NULL::bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me profiles; a articles; nid bigint; par article_comments; top bigint; rto uuid; rname text;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid();
  if not found then raise exception 'سجّل الدخول لترد'; end if;
  if me.banned then raise exception 'حسابك موقوف'; end if;
  select * into a from articles where id = p_article;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  if a.category = 'castle' and not me.is_admin and a.created_at + make_interval(hours => gs('castle_topic_hours')::int) < now()
     and exists (select 1 from profiles where id = a.author_id and is_admin) then
    raise exception 'أُغلق باب الآراء في هذا الموضوع';
  end if;
  if p_parent is not null then
    select * into par from article_comments where id = p_parent and article_id = p_article;
    if not found then raise exception 'الرد غير موجود'; end if;
    top := coalesce(par.parent_id, par.id); rto := par.author_id;
    select case when is_admin then 'المايستر الأكبر' else username end into rname from profiles where id = rto;
  end if;
  p_body := trim(p_body);
  if char_length(p_body) < 2 or char_length(p_body) > 1000 then raise exception 'الرد من حرفين إلى 1000 حرف'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p_body)) > 0) then
    raise exception 'الرد يحتوي على ألفاظ غير لائقة، عدّله ثم أرسله';
  end if;
  if not me.is_admin and (select count(*) from article_comments where author_id = me.id and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'أرسلت ردوداً كثيرة، انتظر قليلاً';
  end if;
  insert into article_comments (article_id, author_id, body, parent_id, reply_to_name) values (p_article, me.id, p_body, top, rname) returning id into nid;
  if rto is not null and rto <> me.id then
    insert into comment_notifs (user_id, comment_id, kind) values (rto, nid, 'reply') on conflict do nothing;
  end if;
  if a.author_id <> me.id and a.author_id is distinct from rto then
    insert into comment_notifs (user_id, comment_id, kind) values (a.author_id, nid, 'article') on conflict do nothing;
  end if;
  if a.category = 'castle' and not me.is_admin and exists (select 1 from profiles where id = a.author_id and is_admin) then
    insert into castle_reply_rewards (article_id, user_id, comment_id) values (a.id, me.id, nid) on conflict do nothing;
    if found then
      perform gift_apply(me.id, gs('castle_reply_stars')::bigint, gs('castle_reply_wood')::int, gs('castle_reply_iron')::int, gs('castle_reply_grain')::int, 0, '{}'::jsonb, 0);
      if gs('castle_reply_inf') > 0 then perform inf_tag('castle_reply', a.title); update profiles set influence = influence + gs('castle_reply_inf')::int where id = me.id; end if;
    end if;
  end if;
  perform log_act(me.id, 'article', 'ردّ على ' || case when rname is not null then rname || ' في ' else '' end || 'مقال «' || a.title || '»: ' || left(p_body, 80));
  return nid;
end $function$;

create or replace function castle_topic_info(p_article bigint) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('topic', true,
    'claimed', exists (select 1 from castle_reply_rewards r where r.article_id = a.id and r.user_id = auth.uid()),
    'ends_at', a.created_at + make_interval(hours => gs('castle_topic_hours')::int),
    'closed', a.created_at + make_interval(hours => gs('castle_topic_hours')::int) < now(),
    'stars', gs('castle_reply_stars'), 'inf', gs('castle_reply_inf'), 'wood', gs('castle_reply_wood'), 'iron', gs('castle_reply_iron'), 'grain', gs('castle_reply_grain'))
  from articles a join profiles p on p.id = a.author_id
  where a.id = p_article and a.category = 'castle' and p.is_admin $$;

create or replace function castle_topic_letter() returns trigger
language plpgsql security definer set search_path = public as $$
declare h int := gs('castle_topic_hours')::int;
begin
  if new.category = 'castle' and new.status = 'approved' and exists (select 1 from profiles where id = new.author_id and is_admin) then
    insert into messages (title, body) values ('آراء القلعة',
      'طرحتُ في «آراء القلعة» موضوعاً جديداً بعنوان «' || new.title || '».' || chr(10) || chr(10)
      || 'ويسعدني أن أقرأ آراءكم فيه، ولكل من يشارك برأيه مكافأة. ويبقى باب الآراء مفتوحاً '
      || case when h % 24 = 0 then case h / 24 when 1 then 'يوماً واحداً' when 2 then 'يومين' when 3 then 'ثلاثة أيام' when 4 then 'أربعة أيام' when 5 then 'خمسة أيام' when 6 then 'ستة أيام' when 7 then 'سبعة أيام' when 8 then 'ثمانية أيام' when 9 then 'تسعة أيام' when 10 then 'عشرة أيام' else (h / 24) || ' يوماً' end
              else h || ' ساعة' end || '، ثم يُغلق.' || chr(10) || chr(10)
      || 'تجدونه في صفحة المقالات.' || chr(10) || chr(10) || 'المايستر الأكبر');
  end if;
  return new;
end $$;

-- ===== من run_now_76.sql =====
-- مدة مواضيع آراء القلعة: يومان
update game_settings set value = 48 where key = 'castle_topic_hours';

-- ===== من run_now_77.sql =====
-- رسالة آراء القلعة دون ذكر المدة
create or replace function castle_topic_letter() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.category = 'castle' and new.status = 'approved' and exists (select 1 from profiles where id = new.author_id and is_admin) then
    insert into messages (title, body) values ('آراء القلعة',
      'طرحتُ في «آراء القلعة» موضوعاً جديداً بعنوان «' || new.title || '».' || chr(10) || chr(10)
      || 'ويسعدني أن أقرأ آراءكم فيه، ولكل من يشارك برأيه مكافأة.' || chr(10) || chr(10)
      || 'تجدونه في صفحة المقالات.' || chr(10) || chr(10) || 'المايستر الأكبر');
  end if;
  return new;
end $$;

-- ===== من run_now_78.sql =====
-- آراء القلعة: حالة رسالة الموضوع للمايستر، وإرسالها يدوياً إن لم تُرسل
create or replace function castle_topic_info(p_article bigint) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('topic', true,
    'claimed', exists (select 1 from castle_reply_rewards r where r.article_id = a.id and r.user_id = auth.uid()),
    'ends_at', a.created_at + make_interval(hours => gs('castle_topic_hours')::int),
    'closed', a.created_at + make_interval(hours => gs('castle_topic_hours')::int) < now(),
    'letter', case when is_admin() then exists (select 1 from messages m where m.title = 'آراء القلعة' and position('«' || a.title || '»' in m.body) > 0) end,
    'stars', gs('castle_reply_stars'), 'inf', gs('castle_reply_inf'), 'wood', gs('castle_reply_wood'), 'iron', gs('castle_reply_iron'), 'grain', gs('castle_reply_grain'))
  from articles a join profiles p on p.id = a.author_id
  where a.id = p_article and a.category = 'castle' and p.is_admin $$;
grant execute on function castle_topic_info(bigint) to anon, authenticated;

create or replace function admin_send_castle_letter(p_article bigint) returns void
language plpgsql security definer set search_path = public as $$
declare t text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select title into t from articles where id = p_article and category = 'castle';
  if t is null then raise exception 'الموضوع غير موجود'; end if;
  insert into messages (title, body) values ('آراء القلعة',
    'طرحتُ في «آراء القلعة» موضوعاً جديداً بعنوان «' || t || '».' || chr(10) || chr(10)
    || 'ويسعدني أن أقرأ آراءكم فيه، ولكل من يشارك برأيه مكافأة.' || chr(10) || chr(10)
    || 'تجدونه في صفحة المقالات.' || chr(10) || chr(10) || 'المايستر الأكبر');
end $$;
grant execute on function admin_send_castle_letter(bigint) to authenticated;

-- عدّاد مكافأة الرد: كل ضغطة من المايستر تمنح الرد مكافأة الرد مرة أخرى
create or replace function admin_bonus_comment(p_comment bigint) returns int
language plpgsql security definer set search_path = public as $$
declare c article_comments; t text; n int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into c from article_comments where id = p_comment for update;
  if not found then raise exception 'الرد غير موجود'; end if;
  select title into t from articles where id = c.article_id;
  perform admin_gift(c.author_id, gs('castle_reply_stars')::bigint,
    jsonb_build_object('wood', gs('castle_reply_wood'), 'iron', gs('castle_reply_iron'), 'grain', gs('castle_reply_grain')),
    '{}'::jsonb, 'تقديراً لردّك على «' || t || '»', gs('castle_reply_inf')::int);
  n := coalesce((c.bonus->>'n')::int, 0) + 1;
  update article_comments set bonus = coalesce(bonus, '{}'::jsonb) || jsonb_build_object('at', now(), 'n', n) where id = c.id;
  return n;
end $$;
grant execute on function admin_bonus_comment(bigint) to authenticated;
-- تثبيت مواضيع المايستر في «آراء القلعة» أعلى المقالات حتى انتهاء مدتها
create or replace function active_castle_topics() returns table(id bigint, ends_at timestamptz)
language sql stable security definer set search_path = public as $$
  select a.id, a.created_at + make_interval(hours => gs('castle_topic_hours')::int)
  from articles a join profiles p on p.id = a.author_id
  where a.category = 'castle' and a.status = 'approved' and p.is_admin
    and a.created_at + make_interval(hours => gs('castle_topic_hours')::int) > now()
  order by a.created_at desc $$;
grant execute on function active_castle_topics() to anon, authenticated;
select 'تم' as "آراء القلعة كاملة";
