-- إظهار سيد أراضي التاج في قائمة سادة الممالك
create or replace function region_lords_list()
returns table(ord int, region text, title text, id uuid, name text, family_code text, family_name text, gender text)
language sql stable security definer set search_path = public as $$
  with r(ord, region) as (values (1, 'الشمال'), (2, 'وادي آرن'), (3, 'أراضي الغرب'), (4, 'منطقة المرعى'), (5, 'أراضي الثالوث'), (6, 'جزر الحديد'), (7, 'أراضي العاصفة'), (8, 'دورن'), (9, 'أراضي التاج'))
  select r.ord, r.region, case when p.gender = 'f' then rt.title_f else rt.title_m end, p.id, p.username, p.family_code, f.name_ar, p.gender
  from r join region_titles rt on rt.region = r.region
  left join region_lords l on l.region = r.region
  left join profiles p on p.id = l.id and not p.banned
  left join families f on f.code = p.family_code
  order by r.ord $$;
select region, name from region_lords_list() where region = 'أراضي التاج';
