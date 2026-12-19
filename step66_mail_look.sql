-- رسائل اللاعبين: معرفة من كتب آخر رسالة
drop function if exists admin_mail_threads();
create or replace function admin_mail_threads()
returns table(player uuid, name text, family_code text, family_name text, last_body text, last_at timestamptz, last_mine boolean, unread integer, total integer)
language plpgsql stable security definer set search_path = public as $$
declare m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
    with t as (select case when d.from_id = m then d.to_id else d.from_id end p, d.* from direct_messages d where m in (d.from_id, d.to_id)),
    l as (select distinct on (t.p) t.p, t.body, t.created_at, t.from_id = m mine from t order by t.p, t.created_at desc)
    select p.id, p.username, p.family_code, f.name_ar, l.body, max(t.created_at) filter (where t.from_id = p.id), l.mine,
      count(*) filter (where t.to_id = m and t.read_at is null)::int, count(*)::int
    from t join profiles p on p.id = t.p join l on l.p = p.id left join families f on f.code = p.family_code
    group by p.id, p.username, p.family_code, f.name_ar, l.body, l.mine
    having count(*) filter (where t.from_id = p.id) > 0
    order by (count(*) filter (where t.to_id = m and t.read_at is null) > 0) desc, 6 desc;
end $$;
grant execute on function admin_mail_threads() to authenticated;
select 'تم' as "شكل رسائل اللاعبين";
