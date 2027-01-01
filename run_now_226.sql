-- آراء القلعة في لوحة المايستر: ردود اللاعبين على آرائه وتنبيهاتها، منفصلة عن «الردود عليك»
create or replace function notif_is_castle(p_comment bigint, p_user uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from article_comments c join articles a on a.id = c.article_id where c.id = p_comment and a.category = 'castle' and a.author_id = p_user) $$;
revoke execute on function notif_is_castle(bigint, uuid) from public, anon, authenticated;

-- «الردود عليك» بدون ردود آراء القلعة
create or replace function my_comment_notifs() returns table(id bigint, article_id bigint, title text, name text, family_code text, is_admin boolean, body text, created_at timestamptz, seen boolean, kind text)
language sql stable security definer set search_path = public as $$
  select c.id, a.id, a.title, p.username, p.family_code, p.is_admin, left(c.body, 160), c.created_at, n.seen, n.kind
  from comment_notifs n join article_comments c on c.id = n.comment_id join articles a on a.id = c.article_id join profiles p on p.id = c.author_id
  where n.user_id = auth.uid() and not (a.category = 'castle' and a.author_id = n.user_id) order by c.created_at desc limit 60 $$;
create or replace function mark_comment_notifs_read() returns void language sql security definer set search_path = public as $$
  update comment_notifs n set seen = true where n.user_id = auth.uid() and not n.seen and not notif_is_castle(n.comment_id, n.user_id) $$;
create or replace function comment_notifs_unread() returns integer language sql stable security definer set search_path = public as $$
  select count(*)::int from comment_notifs n where n.user_id = auth.uid() and not n.seen and not notif_is_castle(n.comment_id, n.user_id) $$;

do $$
declare d text := pg_get_functiondef('public.admin_report_counts()'::regprocedure);
  a text := '''cmts'', (select count(*) from comment_notifs where user_id = auth.uid() and not seen)';
begin
  if position('notif_is_castle' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise notice 'لم يُعثر على عدّاد الردود'; return; end if;
  execute replace(d, a, '''cmts'', (select count(*) from comment_notifs n where n.user_id = auth.uid() and not n.seen and not notif_is_castle(n.comment_id, n.user_id))');
end $$;

-- عدد الردود الجديدة على آراء القلعة
create or replace function admin_castle_new() returns int language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then return 0; end if;
  return (select count(*) from comment_notifs n where n.user_id = auth.uid() and not n.seen and notif_is_castle(n.comment_id, n.user_id));
end $$;

-- آراء القلعة التي كتبها المايستر
create or replace function admin_castle_topics() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(x order by x.created_at desc) from (
    select a.id, a.title, a.created_at,
      a.created_at + make_interval(hours => gs('castle_topic_hours')::int) ends_at,
      a.created_at + make_interval(hours => gs('castle_topic_hours')::int) < now() closed,
      (select count(distinct c.author_id) from article_comments c join profiles p on p.id = c.author_id where c.article_id = a.id and not p.is_admin) players,
      (select count(*) from article_comments c where c.article_id = a.id) total,
      (select count(*) from comment_notifs n join article_comments c on c.id = n.comment_id where c.article_id = a.id and n.user_id = auth.uid() and not n.seen) fresh,
      (select max(c.created_at) from article_comments c where c.article_id = a.id) last_at
    from articles a where a.category = 'castle' and a.author_id = auth.uid() and a.status = 'approved') x), '[]'::json);
end $$;

-- ردود رأي واحد
create or replace function admin_castle_replies(p_article bigint) returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return coalesce((select json_agg(json_build_object('id', c.id, 'parent_id', c.parent_id, 'author_id', c.author_id, 'name', p.username, 'family_code', p.family_code,
      'is_admin', p.is_admin, 'reply_to', c.reply_to_name, 'body', c.body, 'created_at', c.created_at,
      'fresh', exists (select 1 from comment_notifs n where n.comment_id = c.id and n.user_id = auth.uid() and not n.seen)) order by c.created_at)
    from article_comments c join profiles p on p.id = c.author_id where c.article_id = p_article), '[]'::json);
end $$;

create or replace function admin_castle_seen(p_article bigint) returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  update comment_notifs n set seen = true from article_comments c where c.id = n.comment_id and c.article_id = p_article and n.user_id = auth.uid() and not n.seen;
end $$;

revoke execute on function admin_castle_new(), admin_castle_topics(), admin_castle_replies(bigint), admin_castle_seen(bigint) from public, anon;
grant execute on function admin_castle_new(), admin_castle_topics(), admin_castle_replies(bigint), admin_castle_seen(bigint) to authenticated;

select 'تم' as "آراء القلعة في اللوحة";
