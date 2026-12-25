-- اللاعبون الخاملون: قائمة من لم يكتبوا أي مقال، مع آخر ظهور لكل منهم
create or replace function admin_no_articles() returns table (id uuid, username text, family_code text, family text, last_seen timestamptz, created_at timestamptz, articles int, banned boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select p.id, p.username, p.family_code, f.name_ar, p.last_seen, p.created_at, 0, p.banned
  from profiles p left join families f on f.code = p.family_code
  where not p.is_admin and not exists (select 1 from articles a where a.author_id = p.id and a.status = 'approved')
  order by coalesce(p.last_seen, p.created_at);
end $$;
grant execute on function admin_no_articles() to authenticated;
select 'تم' as "من لم يكتبوا";
