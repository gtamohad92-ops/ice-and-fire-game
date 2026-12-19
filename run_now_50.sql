-- صفحتا العائلات وسادة القلاع للمايستر الأكبر وحده
create or replace function families_roster() returns json
language plpgsql stable security definer set search_path = public as $$
declare r json;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  with m as (
    select p.id, p.username, p.gender, p.family_code, p.influence, p.created_at,
           (select c.name_ar from castles c where c.holder_id = p.id limit 1) castle
    from profiles p where not p.is_admin and not p.banned and p.family_code is not null)
  select coalesce(json_agg(x order by x.members desc, x.sort), '[]'::json) into r from (
    select f.code, f.name_ar, f.region, f.sort, count(m.id) members,
           (select count(*) from castles c where c.owner_family = f.code) castles,
           json_agg(json_build_object('id', m.id, 'name', m.username, 'gender', m.gender, 'castle', m.castle, 'influence', m.influence)
                    order by m.influence desc, m.created_at) list
    from families f join m on m.family_code = f.code
    group by f.code, f.name_ar, f.region, f.sort) x;
  return r;
end $$;

create or replace function castle_lords()
returns table(castle_id int, castle text, region text, owner_family text, owner_name text, home_name text,
              holder_id uuid, holder_name text, holder_family text, holder_family_name text, gender text, away boolean, since timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query
  select c.id, c.name_ar, c.region, c.owner_family, fo.name_ar, fh.name_ar,
         p.id, p.username, p.family_code, fp.name_ar, p.gender, coalesce(p.lord_away_until > now(), false), c.captured_at
  from castles c join profiles p on p.id = c.holder_id
  left join families fo on fo.code = c.owner_family
  left join families fh on fh.code = c.home_family
  left join families fp on fp.code = p.family_code
  order by c.sort;
end $$;
select 'تم' as "العائلات وسادة القلاع للمايستر";
