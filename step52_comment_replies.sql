-- ===== الرد على الرد =====
alter table article_comments add column if not exists parent_id bigint references article_comments(id) on delete cascade;
alter table article_comments add column if not exists reply_to_name text;
create index if not exists article_comments_parent on article_comments (parent_id);

create table if not exists comment_notifs (
  user_id uuid not null references profiles(id) on delete cascade,
  comment_id bigint not null references article_comments(id) on delete cascade,
  kind text not null,               -- article: رد على مقالك · reply: رد على ردك
  seen boolean not null default false,
  primary key (user_id, comment_id));
create index if not exists comment_notifs_user on comment_notifs (user_id, seen);
alter table comment_notifs enable row level security;
revoke all on comment_notifs from anon, authenticated;

-- نقل التنبيهات السابقة
insert into comment_notifs (user_id, comment_id, kind, seen)
  select a.author_id, c.id, 'article', c.author_seen from article_comments c join articles a on a.id = c.article_id
  where c.author_id <> a.author_id on conflict do nothing;

drop function if exists add_comment(bigint, text);
create or replace function add_comment(p_article bigint, p_body text, p_parent bigint default null) returns bigint
language plpgsql security definer set search_path = public as $$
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
  perform log_act(me.id, 'article', 'ردّ على ' || case when rname is not null then rname || ' في ' else '' end || 'مقال «' || a.title || '»: ' || left(p_body, 80));
  return nid;
end $$;

drop function if exists article_comments_list(bigint);
create or replace function article_comments_list(p_article bigint) returns table(id bigint, author_id uuid, name text, family_code text, is_admin boolean, body text, created_at timestamptz, edited_at timestamptz, parent_id bigint, reply_to_name text)
language sql stable security definer set search_path = public as $$
  select c.id, c.author_id, p.username, p.family_code, p.is_admin, c.body, c.created_at, c.edited_at, c.parent_id, c.reply_to_name
  from article_comments c join profiles p on p.id = c.author_id
  where c.article_id = p_article order by c.created_at, c.id limit 1000 $$;

drop function if exists my_comment_notifs();
create or replace function my_comment_notifs() returns table(id bigint, article_id bigint, title text, name text, family_code text, is_admin boolean, body text, created_at timestamptz, seen boolean, kind text)
language sql stable security definer set search_path = public as $$
  select c.id, a.id, a.title, p.username, p.family_code, p.is_admin, left(c.body, 160), c.created_at, n.seen, n.kind
  from comment_notifs n join article_comments c on c.id = n.comment_id join articles a on a.id = c.article_id join profiles p on p.id = c.author_id
  where n.user_id = auth.uid() order by c.created_at desc limit 60 $$;

create or replace function comment_notifs_unread() returns int
language sql stable security definer set search_path = public as $$
  select count(*)::int from comment_notifs where user_id = auth.uid() and not seen $$;

create or replace function mark_comment_notifs_read() returns void
language sql security definer set search_path = public as $$
  update comment_notifs set seen = true where user_id = auth.uid() and not seen $$;

grant execute on function add_comment(bigint, text, bigint), article_comments_list(bigint) to authenticated;
grant execute on function article_comments_list(bigint) to anon;
grant execute on function my_comment_notifs(), comment_notifs_unread(), mark_comment_notifs_read() to authenticated;
select 'تم' as "الرد على الرد";
