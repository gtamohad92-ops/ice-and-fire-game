-- ===== بطاقة اللاعب: قلعته وقلاع عائلته =====
create or replace function public_profile(p_id uuid) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'id', p.id, 'name', p.username, 'gender', p.gender, 'family_code', p.family_code,
    'family', f.name_ar, 'region', f.region,
    'castle', (select c.name_ar from castles c where c.holder_id = p.id limit 1),
    'family_castles', coalesce((select json_agg(json_build_object('name', c.name_ar, 'home', c.home_family = p.family_code,
                         'holder', (select h.username from profiles h where h.id = c.holder_id)) order by c.sort, c.name_ar)
                       from castles c where c.owner_family = p.family_code), '[]'::json),
    'articles', (select count(*) from articles a where a.author_id = p.id and a.status = 'approved'))
  from profiles p left join families f on f.code = p.family_code
  where p.id = p_id and not p.is_admin
$$;
grant execute on function public_profile(uuid) to anon, authenticated;
select 'تم' as "بطاقة اللاعب";
