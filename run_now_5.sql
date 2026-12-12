-- شغّل هذا الملف كاملاً مرة واحدة (الألقاب)
-- الخطوة 11: ألقاب أوائل الكتّاب (حسب مجموع الكلمات في المقالات المنشورة)

create table if not exists titles (
  rank int primary key,
  title_m text not null,
  title_f text not null
);
insert into titles (rank, title_m, title_f) values
  (1,  'ملك الممالك السبع',   'ملكة الممالك السبع'),
  (2,  'يد الملك',            'يد الملكة'),
  (3,  'مايستر رئيس',         'مايستر رئيس'),
  (4,  'مايستر',              'مايستر'),
  (5,  'سيد الهمسات',         'سيدة الهمسات'),
  (6,  'قيم القوانين',        'قيم القوانين'),
  (7,  'أمين النقد',          'أمينة النقد'),
  (8,  'قيم السفن',           'قيم السفن'),
  (9,  'قائد الحرس الملكي',   'قائدة الحرس الملكي'),
  (10, 'لورد',                'ليدي'),
  (11, 'فارس مالك للأراضي',   'فارسة مالكة للأراضي'),
  (12, 'مرافق',               'مرافق')
on conflict (rank) do update set title_m = excluded.title_m, title_f = excluded.title_f;
alter table titles enable row level security;
drop policy if exists "titles readable" on titles;
create policy "titles readable" on titles for select using (true);
grant select on titles to anon, authenticated;

-- الترتيب مع الألقاب (يراه الجميع؛ الرمزيات للمايستر فقط). من لم يكتب شيئاً لا يأخذ لقباً
drop function if exists writers_leaderboard();
create or replace function writers_leaderboard() returns table(
  id uuid, rank int, username text, family text, login_code text, articles int, words bigint, title text)
language sql security definer stable set search_path = public as $$
  with r as (
    select p.id, p.username, p.gender, p.login_code, p.created_at, f.name_ar as family,
           count(a.id)::int as articles, coalesce(sum(a.word_count), 0)::bigint as words
    from profiles p
    left join families f on f.code = p.family_code
    left join articles a on a.author_id = p.id and a.status = 'approved'
    where not p.is_admin
    group by p.id, f.name_ar
  ), ranked as (
    select r.*, (row_number() over (order by words desc, articles desc, created_at))::int as rk from r
  )
  select ranked.id, rk, username, family,
         case when is_admin() then login_code else null end,
         articles, words,
         case when words > 0 then (select case when ranked.gender = 'f' then t.title_f else t.title_m end from titles t where t.rank = rk) end
  from ranked order by rk limit 100
$$;
grant execute on function writers_leaderboard() to anon, authenticated;
