-- رسائل اللاعبين: تظهر فقط محادثات من راسل المايستر، والأحدث وصولاً في الأعلى
create or replace function admin_mail_threads()
returns table(player uuid, name text, family_code text, last_body text, last_at timestamptz, unread integer, total integer)
language plpgsql stable security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    with t as (select case when d.from_id = m then d.to_id else d.from_id end p, d.* from direct_messages d where m in (d.from_id, d.to_id))
    select p.id, p.username, p.family_code,
      (select t2.body from t t2 where t2.p = p.id order by t2.created_at desc limit 1),
      max(t.created_at) filter (where t.from_id = p.id),
      count(*) filter (where t.to_id = m and t.read_at is null)::int, count(*)::int
    from t join profiles p on p.id = t.p
    group by p.id, p.username, p.family_code
    having count(*) filter (where t.from_id = p.id) > 0
    order by (count(*) filter (where t.to_id = m and t.read_at is null) > 0) desc, 5 desc;
end $$;
select 'تم' as "ترتيب رسائل اللاعبين";
