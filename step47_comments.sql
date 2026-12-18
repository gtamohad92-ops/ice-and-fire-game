-- ===== الردود على المقالات =====
create table if not exists article_comments (
  id bigserial primary key,
  article_id bigint not null references articles(id) on delete cascade,
  author_id uuid not null references profiles(id) on delete cascade,
  body text not null,
  created_at timestamptz not null default now(),
  edited_at timestamptz);
create index if not exists article_comments_article on article_comments (article_id, created_at);
alter table article_comments enable row level security;
drop policy if exists "read comments" on article_comments;
create policy "read comments" on article_comments for select using (true);
revoke insert, update, delete on article_comments from anon, authenticated;
grant select on article_comments to anon, authenticated;

create or replace function article_comments_list(p_article bigint) returns table(id bigint, author_id uuid, name text, family_code text, is_admin boolean, body text, created_at timestamptz, edited_at timestamptz)
language sql stable security definer set search_path = public as $$
  select c.id, c.author_id, p.username, p.family_code, p.is_admin, c.body, c.created_at, c.edited_at
  from article_comments c join profiles p on p.id = c.author_id
  where c.article_id = p_article order by c.created_at, c.id limit 500 $$;

create or replace function add_comment(p_article bigint, p_body text) returns bigint
language plpgsql security definer set search_path = public as $$
declare me profiles; a articles; nid bigint;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid();
  if not found then raise exception 'سجّل الدخول لترد'; end if;
  if me.banned then raise exception 'حسابك موقوف'; end if;
  select * into a from articles where id = p_article;
  if not found or a.status <> 'approved' then raise exception 'المقال غير موجود'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 2 or char_length(p_body) > 1000 then raise exception 'الرد من حرفين إلى 1000 حرف'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p_body)) > 0) then
    raise exception 'الرد يحتوي على ألفاظ غير لائقة، عدّله ثم أرسله';
  end if;
  if not me.is_admin and (select count(*) from article_comments where author_id = me.id and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'أرسلت ردوداً كثيرة، انتظر قليلاً';
  end if;
  insert into article_comments (article_id, author_id, body) values (p_article, me.id, p_body) returning id into nid;
  perform log_act(me.id, 'article', 'ردّ على مقال «' || a.title || '»: ' || left(p_body, 80));
  return nid;
end $$;

create or replace function admin_edit_comment(p_id bigint, p_body text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 1 or char_length(p_body) > 1000 then raise exception 'الرد من حرف إلى 1000 حرف'; end if;
  update article_comments set body = p_body, edited_at = now() where id = p_id;
  if not found then raise exception 'الرد غير موجود'; end if;
end $$;

create or replace function admin_delete_comment(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  delete from article_comments where id = p_id;
end $$;

grant execute on function article_comments_list(bigint) to anon, authenticated;
grant execute on function add_comment(bigint, text), admin_edit_comment(bigint, text), admin_delete_comment(bigint) to authenticated;
select 'تم' as "الردود";
