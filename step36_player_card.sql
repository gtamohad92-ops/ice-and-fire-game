-- شغّل هذا الملف كاملاً مرة واحدة (بطاقة اللاعب)
-- الخطوة 36: بيانات عامة للاعب يراها الجميع: الاسم، العائلة، القلعة، عدد المقالات

create or replace function public_profile(p_id uuid) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'id', p.id, 'name', p.username, 'gender', p.gender, 'family_code', p.family_code,
    'family', f.name_ar, 'region', f.region,
    'castle', (select c.name_ar from castles c where c.holder_id = p.id limit 1),
    'articles', (select count(*) from articles a where a.author_id = p.id and a.status = 'approved'))
  from profiles p left join families f on f.code = p.family_code
  where p.id = p_id and not p.is_admin
$$;
grant execute on function public_profile(uuid) to anon, authenticated;

select 'تم تجهيز بطاقة اللاعب' as "النتيجة";
