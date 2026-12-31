-- رتب السفن التجارية: تتطور السفينة بعدد رحلاتها، فيزيد ربحها ويقل خطرها وتقصر مدتها
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('essos_r2_trips', 5, 'رتبة «سفينة مجرّبة»: عدد الرحلات', 'essos', 50, 1, 10000),
  ('essos_r2_profit', 5, 'رتبة «سفينة مجرّبة»: زيادة الربح (%)', 'essos', 51, 0, 1000),
  ('essos_r2_risk', 2, 'رتبة «سفينة مجرّبة»: نقص الخطر (%)', 'essos', 52, 0, 100),
  ('essos_r2_time', 5, 'رتبة «سفينة مجرّبة»: قِصر المدة (%)', 'essos', 53, 0, 90),
  ('essos_r3_trips', 15, 'رتبة «سفينة متمرّسة»: عدد الرحلات', 'essos', 54, 1, 10000),
  ('essos_r3_profit', 10, 'رتبة «سفينة متمرّسة»: زيادة الربح (%)', 'essos', 55, 0, 1000),
  ('essos_r3_risk', 4, 'رتبة «سفينة متمرّسة»: نقص الخطر (%)', 'essos', 56, 0, 100),
  ('essos_r3_time', 10, 'رتبة «سفينة متمرّسة»: قِصر المدة (%)', 'essos', 57, 0, 90),
  ('essos_r4_trips', 30, 'رتبة «سفينة مخضرمة»: عدد الرحلات', 'essos', 58, 1, 10000),
  ('essos_r4_profit', 15, 'رتبة «سفينة مخضرمة»: زيادة الربح (%)', 'essos', 59, 0, 1000),
  ('essos_r4_risk', 6, 'رتبة «سفينة مخضرمة»: نقص الخطر (%)', 'essos', 60, 0, 100),
  ('essos_r4_time', 15, 'رتبة «سفينة مخضرمة»: قِصر المدة (%)', 'essos', 61, 0, 90),
  ('essos_r5_trips', 50, 'رتبة «سيدة البحار»: عدد الرحلات', 'essos', 62, 1, 10000),
  ('essos_r5_profit', 25, 'رتبة «سيدة البحار»: زيادة الربح (%)', 'essos', 63, 0, 1000),
  ('essos_r5_risk', 8, 'رتبة «سيدة البحار»: نقص الخطر (%)', 'essos', 64, 0, 100),
  ('essos_r5_time', 20, 'رتبة «سيدة البحار»: قِصر المدة (%)', 'essos', 65, 0, 90)
on conflict (key) do nothing;

create or replace function essos_rank(n int) returns int language sql stable security definer set search_path = public as $$
  select case when n >= gs('essos_r5_trips') then 5 when n >= gs('essos_r4_trips') then 4 when n >= gs('essos_r3_trips') then 3 when n >= gs('essos_r2_trips') then 2 else 1 end $$;
create or replace function essos_rank_bonus(n int, k text) returns numeric language sql stable security definer set search_path = public as $$
  select case when essos_rank(coalesce(n, 0)) = 1 then 0 else coalesce(gs('essos_r' || essos_rank(coalesce(n, 0)) || '_' || k), 0) end $$;
create or replace function essos_rank_name(r int) returns text language sql immutable as $$
  select (array['سفينة جديدة', 'سفينة مجرّبة', 'سفينة متمرّسة', 'سفينة مخضرمة', 'سيدة البحار'])[r] $$;
create or replace function essos_rank_info(n int) returns json language sql stable security definer set search_path = public as $$
  select json_build_object('rank', r, 'name', essos_rank_name(r), 'profit', essos_rank_bonus(n, 'profit'), 'risk', essos_rank_bonus(n, 'risk'), 'time', essos_rank_bonus(n, 'time'),
    'from', case when r = 1 then 0 else gs('essos_r' || r || '_trips') end,
    'next', case when r < 5 then gs('essos_r' || (r + 1) || '_trips') end, 'next_name', case when r < 5 then essos_rank_name(r + 1) end,
    'ranks', (select json_agg(json_build_object('rank', k, 'name', essos_rank_name(k), 'trips', case when k = 1 then 0 else gs('essos_r' || k || '_trips') end,
       'profit', case when k = 1 then 0 else gs('essos_r' || k || '_profit') end, 'risk', case when k = 1 then 0 else gs('essos_r' || k || '_risk') end,
       'time', case when k = 1 then 0 else gs('essos_r' || k || '_time') end) order by k) from generate_series(1, 5) k))
  from (select essos_rank(coalesce(n, 0)) r) z $$;

-- الإبحار بمزايا الرتبة
do $$ declare src text; n text;
begin
  src := pg_get_functiondef('public.essos_sail(text,integer,integer,integer,integer,jsonb)'::regprocedure);
  if position('essos_rank_bonus' in src) > 0 then return; end if;
  n := replace(src, 'rk := greatest(0, gs(''essos_'' || p_city || ''_risk'')', 'rk := greatest(0, gs(''essos_'' || p_city || ''_risk'') - essos_rank_bonus(sh.trips, ''risk'')');
  if n = src then raise exception 'لم أجد موضع الخطر في الإبحار'; end if; src := n;
  n := replace(src, 'arr := now() + make_interval(hours => gs(''essos_'' || p_city || ''_hours'')::int);',
    'arr := now() + make_interval(mins => round(gs(''essos_'' || p_city || ''_hours'') * 60 * (100 - essos_rank_bonus(sh.trips, ''time'')) / 100.0)::int);');
  if n = src then raise exception 'لم أجد موضع المدة في الإبحار'; end if; src := n;
  n := replace(src, 'gs(''essos_'' || p_city || ''_profit'')::int, rk, arr', '(gs(''essos_'' || p_city || ''_profit'') + essos_rank_bonus(sh.trips, ''profit''))::int, rk, arr');
  if n = src then raise exception 'لم أجد موضع الربح في الإبحار'; end if;
  execute n;
end $$;

-- صفحة التجارة: رتبة السفينة، والمدة والربح والخطر بعد مزايا الرتبة
do $$ declare src text; n text;
begin
  src := pg_get_functiondef('public.essos_info()'::regprocedure);
  if position('essos_rank_info' in src) > 0 then return; end if;
  n := replace(src, 'json_build_object(''name'', sh.name, ''trips'', sh.trips, ''safe'', sh.safe)', 'json_build_object(''name'', sh.name, ''trips'', sh.trips, ''safe'', sh.safe, ''rank'', essos_rank_info(sh.trips))');
  if n = src then raise exception 'لم أجد موضع السفينة في صفحة التجارة'; end if; src := n;
  n := replace(src, '''hours'', gs(''essos_'' || c || ''_hours''), ''profit'', gs(''essos_'' || c || ''_profit''), ''risk'', gs(''essos_'' || c || ''_risk'')',
    '''hours'', round(gs(''essos_'' || c || ''_hours'') * (100 - essos_rank_bonus(sh.trips, ''time'')) / 100.0, 2), ''profit'', gs(''essos_'' || c || ''_profit'') + essos_rank_bonus(sh.trips, ''profit''), ''risk'', greatest(0, gs(''essos_'' || c || ''_risk'') - essos_rank_bonus(sh.trips, ''risk'')), ''base_hours'', gs(''essos_'' || c || ''_hours''), ''base_profit'', gs(''essos_'' || c || ''_profit''), ''base_risk'', gs(''essos_'' || c || ''_risk'')');
  if n = src then raise exception 'لم أجد موضع المدن في صفحة التجارة'; end if;
  execute n;
end $$;

-- رسالة الترقية من نقابة تجار براڤوس
create or replace function essos_ships_rank_up() returns trigger language plpgsql security definer set search_path = public as $$
declare r int := essos_rank(new.trips);
begin
  if new.trips > old.trips and r > essos_rank(old.trips) then
    perform maester_letter(new.user_id, '§essos:' || json_build_object('k', 'rank', 'ship', new.name, 'trips', new.trips, 'rank', r, 'name', essos_rank_name(r),
      'profit', essos_rank_bonus(new.trips, 'profit'), 'risk', essos_rank_bonus(new.trips, 'risk'), 'time', essos_rank_bonus(new.trips, 'time'),
      'next', case when r < 5 then gs('essos_r' || (r + 1) || '_trips') end, 'next_name', case when r < 5 then essos_rank_name(r + 1) end)::text);
  end if;
  return new;
end $$;
drop trigger if exists essos_ships_rank_up on essos_ships;
create trigger essos_ships_rank_up after update of trips on essos_ships for each row execute function essos_ships_rank_up();

-- لوحة المايستر: رتبة كل سفينة
create or replace function admin_essos_ranks() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return (select coalesce(json_object_agg(r, n), '{}'::json) from (select essos_rank(trips) r, count(*) n from essos_ships group by 1) z);
end $$;
grant execute on function admin_essos_ranks() to authenticated;

select 'تم' as "رتب السفن",
  case when position('essos_rank_bonus' in pg_get_functiondef('public.essos_sail(text,integer,integer,integer,integer,jsonb)'::regprocedure)) > 0 then 'تم' else 'لا' end as "الإبحار",
  case when position('essos_rank_info' in pg_get_functiondef('public.essos_info()'::regprocedure)) > 0 then 'تم' else 'لا' end as "صفحة التجارة";
