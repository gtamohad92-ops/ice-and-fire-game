-- صفحة العائلات: مقر كل عائلة (تملكه أم فقدته) وهل افتتحت تحالفها
create or replace function families_seats() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_object_agg(f.code, json_build_object(
    'seat', s.name_ar, 'owned', s.owner_family = f.code, 'owner', (select name_ar from families where code = s.owner_family),
    'alliance', exists (select 1 from family_alliances a where a.family_code = f.code))), '{}'::json)
  from families f
  left join lateral (select c.name_ar, c.owner_family from castles c where c.home_family = f.code order by c.sort limit 1) s on true $$;
grant execute on function families_seats() to anon, authenticated;
select 'تم' as "مقرات العائلات";
