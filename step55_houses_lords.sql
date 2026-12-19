-- صفحة العائلات وأفرادها + صفحة سادة القلاع
create or replace function families_roster() returns json
language sql stable security definer set search_path = public as $$
  with m as (
    select p.id, p.username, p.gender, p.family_code, p.influence, p.created_at,
           (select c.name_ar from castles c where c.holder_id = p.id limit 1) castle
    from profiles p where not p.is_admin and not p.banned and p.family_code is not null)
  select coalesce(json_agg(x order by x.members desc, x.sort), '[]'::json) from (
    select f.code, f.name_ar, f.region, f.sort, count(m.id) members,
           (select count(*) from castles c where c.owner_family = f.code) castles,
           json_agg(json_build_object('id', m.id, 'name', m.username, 'gender', m.gender, 'castle', m.castle,
                    'influence', case when is_admin() then m.influence end)
                    order by m.influence desc, m.created_at) list
    from families f join m on m.family_code = f.code
    group by f.code, f.name_ar, f.region, f.sort) x
  where auth.uid() is not null $$;

create or replace function castle_lords()
returns table(castle_id int, castle text, region text, owner_family text, owner_name text, home_name text,
              holder_id uuid, holder_name text, holder_family text, holder_family_name text, gender text, away boolean, since timestamptz)
language sql stable security definer set search_path = public as $$
  select c.id, c.name_ar, c.region, c.owner_family, fo.name_ar, fh.name_ar,
         p.id, p.username, p.family_code, fp.name_ar, p.gender, coalesce(p.lord_away_until > now(), false), c.captured_at
  from castles c join profiles p on p.id = c.holder_id
  left join families fo on fo.code = c.owner_family
  left join families fh on fh.code = c.home_family
  left join families fp on fp.code = p.family_code
  where auth.uid() is not null
  order by c.sort $$;
grant execute on function families_roster(), castle_lords() to authenticated;
select 'تم' as "العائلات وسادة القلاع";
