-- الخطوة 6: إخفاء رمزيات الدخول عن اللاعبين + ترتيب الكتّاب للجميع

-- اللاعبون يرون بيانات بعضهم بدون رمزية الدخول ورقم العضوية
revoke select on profiles from anon, authenticated;
grant select (id, username, first_name, family_code, treasury_stars, is_admin, created_at)
  on profiles to anon, authenticated;

-- اللاعب يقرأ ملفه كاملاً (مع رمزيته) عبر هذه الدالة فقط
create or replace function my_profile() returns json
language sql security definer stable set search_path = public as $$
  select row_to_json(p) from profiles p where p.id = auth.uid()
$$;
grant execute on function my_profile() to authenticated;

-- ترتيب الكتّاب: يراه الجميع، والرمزيات تظهر للمايستر فقط
drop function if exists writers_leaderboard();
create or replace function writers_leaderboard() returns table(
  rank int, username text, family text, login_code text, articles int, words bigint)
language sql security definer stable set search_path = public as $$
  select (row_number() over (order by coalesce(sum(a.word_count), 0) desc, count(a.id) desc, p.created_at))::int,
         p.username, f.name_ar,
         case when is_admin() then p.login_code else null end,
         count(a.id)::int, coalesce(sum(a.word_count), 0)::bigint
  from profiles p
  left join families f on f.code = p.family_code
  left join articles a on a.author_id = p.id and a.status = 'approved'
  where not p.is_admin
  group by p.id, p.username, f.name_ar, p.login_code, p.created_at
  order by 1
  limit 100
$$;
grant execute on function writers_leaderboard() to anon, authenticated;
