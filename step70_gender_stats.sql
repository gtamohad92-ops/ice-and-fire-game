-- إحصاء اللاعبين حسب الجنس (للمايستر الأكبر)
create or replace function admin_gender_stats() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object(
    'm', (select count(*) from profiles where not is_admin and gender = 'm'),
    'f', (select count(*) from profiles where not is_admin and gender = 'f'),
    'm_today', (select count(*) from profiles where not is_admin and gender = 'm' and created_at > now() - interval '1 day'),
    'f_today', (select count(*) from profiles where not is_admin and gender = 'f' and created_at > now() - interval '1 day'),
    'families', (select coalesce(json_agg(x order by x.total desc), '[]'::json) from (
       select f.code, f.name_ar, count(*) total, count(*) filter (where p.gender = 'm') m, count(*) filter (where p.gender = 'f') f
       from profiles p join families f on f.code = p.family_code where not p.is_admin group by f.code, f.name_ar) x),
    'list', (select coalesce(json_agg(x order by x.created_at desc), '[]'::json) from (
       select p.id, p.username name, p.family_code, p.gender, p.created_at from profiles p where not p.is_admin) x));
end $$;
grant execute on function admin_gender_stats() to authenticated;
select 'تم' as "إحصاء الجنس";
