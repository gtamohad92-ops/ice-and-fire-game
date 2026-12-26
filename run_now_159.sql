-- قوة التهديد تُحسب من دفاع القلعة نفسها (نسبة عشوائية بين أقل وأعلى نسبة)
update game_settings set value = 70, label = 'قوة التهديد: أقل نسبة من دفاع القلعة (%)', max_v = 1000 where key = 'threat_min';
update game_settings set value = 130, label = 'قوة التهديد: أعلى نسبة من دفاع القلعة (%)', max_v = 1000 where key = 'threat_max';
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('threat_floor', 100, 'أقل قوة للتهديد مهما ضعف دفاع القلعة', 'threats', 3, 0, 100000)
on conflict (key) do nothing;

do $$
declare d text := pg_get_functiondef('public.resolve_threats()'::regprocedure); n text;
begin
  if position('threat_floor' in d) > 0 then return; end if;
  n := regexp_replace(d, 's\s*:=\s*[^;]*random\(\)[^;]*;',
    's := greatest(gs(''threat_floor''), round(castle_defense(c.id) * (gs(''threat_min'') + random() * (gs(''threat_max'') - gs(''threat_min''))) / 100))::int;');
  if n = d then raise exception 'لم يتغير شيء في resolve_threats'; end if;
  execute n;
end $$;
select 'تم' as "قوة التهديدات";
