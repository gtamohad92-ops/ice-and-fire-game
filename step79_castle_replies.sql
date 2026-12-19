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
select 'تم' as "آراء القلعة";
