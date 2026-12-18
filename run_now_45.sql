-- ===== تنبيه الكاتب بالردود على مقالاته =====
alter table article_comments add column if not exists author_seen boolean not null default false;

create or replace function my_comment_notifs() returns table(id bigint, article_id bigint, title text, name text, family_code text, is_admin boolean, body text, created_at timestamptz, seen boolean)
language sql stable security definer set search_path = public as $$
  select c.id, a.id, a.title, p.username, p.family_code, p.is_admin, left(c.body, 160), c.created_at, c.author_seen
  from article_comments c join articles a on a.id = c.article_id join profiles p on p.id = c.author_id
  where a.author_id = auth.uid() and c.author_id <> auth.uid()
  order by c.created_at desc limit 60 $$;

create or replace function comment_notifs_unread() returns int
language sql stable security definer set search_path = public as $$
  select count(*)::int from article_comments c join articles a on a.id = c.article_id
  where a.author_id = auth.uid() and c.author_id <> auth.uid() and not c.author_seen $$;

create or replace function mark_comment_notifs_read() returns void
language sql security definer set search_path = public as $$
  update article_comments c set author_seen = true from articles a
  where a.id = c.article_id and a.author_id = auth.uid() and c.author_id <> auth.uid() and not c.author_seen $$;

grant execute on function my_comment_notifs(), comment_notifs_unread(), mark_comment_notifs_read() to authenticated;
select 'تم' as "تنبيه الردود";
