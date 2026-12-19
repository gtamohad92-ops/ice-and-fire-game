-- نافذة المقالات الجديدة للمايستر الأكبر
create table if not exists maester_read (article_id bigint primary key references articles(id) on delete cascade, read_at timestamptz not null default now());
alter table maester_read enable row level security;

create or replace function admin_new_articles()
returns table(id bigint, title text, category text, at timestamptz, words int, author_id uuid, author text, family_code text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select a.id, a.title, a.category, coalesce(a.approved_at, a.created_at), a.word_count, a.author_id, p.username, p.family_code
    from articles a join profiles p on p.id = a.author_id
    where a.status = 'approved' and not p.is_admin and not exists (select 1 from maester_read r where r.article_id = a.id)
    order by coalesce(a.approved_at, a.created_at) desc limit 300;
end $$;

create or replace function admin_new_articles_count() returns int
language sql stable security definer set search_path = public as $$
  select case when is_admin() then (select count(*)::int from articles a join profiles p on p.id = a.author_id
    where a.status = 'approved' and not p.is_admin and not exists (select 1 from maester_read r where r.article_id = a.id)) else 0 end $$;

create or replace function admin_mark_article_read(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then return; end if;
  insert into maester_read (article_id) values (p_id) on conflict do nothing;
end $$;

create or replace function admin_mark_all_articles_read() returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  insert into maester_read (article_id) select a.id from articles a where a.status = 'approved' on conflict do nothing;
end $$;
grant execute on function admin_new_articles(), admin_new_articles_count(), admin_mark_article_read(bigint), admin_mark_all_articles_read() to authenticated;
select 'تم' as "نافذة المقالات الجديدة";
