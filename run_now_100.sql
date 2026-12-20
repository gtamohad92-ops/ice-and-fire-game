-- تخفيف أثقل طلب في الموقع: المجلس والملك من لقطة التتويج مباشرة بدل حساب ألقاب كل اللاعبين
create or replace function council_ids() returns setof uuid
language sql stable security definer set search_path = public as $$
  select c.id from court_snapshot c join titles t on t.rank = c.rk where c.rk between 2 and 9 $$;

create or replace function current_king() returns uuid
language sql stable security definer set search_path = public as $$
  select c.id from court_snapshot c join titles t on t.rank = c.rk where c.rk = 1 limit 1 $$;
select 'تم' as "تخفيف";
