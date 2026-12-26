-- حرس العائلة 500 (في الإعدادات)، والحامي يضيف دفاع جيشه إلى الحرس
-- والتهديدات تُحسب من متوسط دفاع القلاع المحمية
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('castle_guard', 500, 'دفاع حرس العائلة في كل قلعة (ويُضاف إليه دفاع جيش الحامي)', 'war', 50, 0, 1000000)
on conflict (key) do nothing;

create or replace function castle_garrison() returns bigint language sql stable as $$ select gs('castle_guard')::bigint $$;

create or replace function castle_defense(p_castle integer) returns bigint
language sql stable security definer set search_path = public as $$
  select case when c.holder_id is null or lord_is_away(c.holder_id) then castle_garrison()
              else castle_garrison() + (round((army_power(c.holder_id)).def * 1.25 / 10.0) * 10)::bigint end
  from castles c where c.id = p_castle $$;

-- المعارك على القلاع: الحرس + جيش الحامي
do $$
declare f record; d text; n text; cnt int := 0;
begin
  for f in select p.oid, p.proname from pg_proc p join pg_namespace s on s.oid = p.pronamespace
           where s.nspname = 'public' and p.prokind = 'f' and pg_get_functiondef(p.oid) like '%(army_power(h.id)).def * 1.25%' loop
    d := pg_get_functiondef(f.oid);
    n := replace(d, '(army_power(h.id)).def * 1.25', 'castle_garrison() + (army_power(h.id)).def * 1.25');
    n := replace(n, 'castle_garrison() + castle_garrison() + ', 'castle_garrison() + ');
    if n <> d then execute n; cnt := cnt + 1; end if;
  end loop;
  raise notice 'عُدّلت % دالة', cnt;
end $$;

-- التهديدات من متوسط دفاع القلاع المحمية
do $$
declare d text := pg_get_functiondef('public.resolve_threats()'::regprocedure); n text;
begin
  if position('castle_defense(x.id)' in d) > 0 then return; end if;
  n := regexp_replace(d, 's\s*:=\s*[^;]*random\(\)[^;]*;',
    's := greatest(gs(''threat_floor''), round((select avg(castle_defense(x.id)) from castles x join profiles px on px.id = x.holder_id where not px.is_admin) * (gs(''threat_min'') + random() * (gs(''threat_max'') - gs(''threat_min''))) / 100))::int;');
  if n = d then raise exception 'لم يتغير شيء في resolve_threats'; end if;
  execute n;
end $$;
update game_settings set label = 'قوة التهديد: أقل نسبة من متوسط دفاع القلاع المحمية (%)' where key = 'threat_min';
update game_settings set label = 'قوة التهديد: أعلى نسبة من متوسط دفاع القلاع المحمية (%)' where key = 'threat_max';
select 'تم' as "دفاع القلاع والتهديدات", (select round(avg(castle_defense(x.id))) from castles x where x.holder_id is not null) as "متوسط دفاع القلاع المحمية الآن";
