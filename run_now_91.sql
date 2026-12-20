-- سادة العائلات: لكل عائلة سيد من أعلى أفرادها نفوذاً، يحمل لقب مقرها ما دامت تملكه
create or replace function family_lords_list() returns table (family_code text, family_name text, id uuid, name text, gender text,
  seat text, seat_owned boolean, seat_holder text, members bigint)
language sql stable security definer set search_path = public as $$
  select f.code, f.name_ar, p.id, p.username, p.gender,
         s.name_ar, s.owner_family = f.code, (select name_ar from families where code = s.owner_family), m.n
  from families f
  join lateral (select count(*) n from profiles x where x.family_code = f.code and not x.is_admin and not x.banned) m on m.n > 0
  left join profiles p on p.id = family_head_id(f.code)
  left join lateral (select c.name_ar, c.owner_family from castles c where c.home_family = f.code order by c.sort limit 1) s on true
  order by (s.owner_family = f.code) desc nulls last, m.n desc, f.name_ar $$;
grant execute on function family_lords_list() to anon, authenticated;
select 'تم' as "سادة العائلات";
