-- المجلس المصغر: أصحاب ألقاب البلاط من يد الملك إلى قائد الحرس الملكي (عدا لقب «مايستر»)
create or replace function small_council()
returns table(rank int, title text, id uuid, name text, family_code text, family_name text, gender text)
language sql stable security definer set search_path = public as $$
  select t.rank, case when p.gender = 'f' then t.title_f else t.title_m end, p.id, p.username, p.family_code, f.name_ar, p.gender
  from titles t
  left join court_snapshot s on s.rk = t.rank
  left join profiles p on p.id = s.id and not p.banned
  left join families f on f.code = p.family_code
  where t.rank in (2, 3, 5, 6, 7, 8, 9)
  order by t.rank $$;
grant execute on function small_council() to anon, authenticated;
select 'تم' as "المجلس المصغر";
