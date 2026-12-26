-- حظ المعركة: يضيق إلى 90%-110%، ويُحفظ في التقرير ليعرف اللاعب أثره
alter table battles add column if not exists atk_luck smallint, add column if not exists def_luck smallint;

do $$
declare f record; d text; n text; cnt int := 0;
begin
  for f in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
           where s.nspname = 'public' and p.prokind = 'f'
             and (pg_get_functiondef(p.oid) like '%0.85 + random() * 0.3%' or pg_get_functiondef(p.oid) like '%insert into battles%') loop
    d := pg_get_functiondef(f.oid);
    n := replace(d, '(0.85 + random() * 0.30)', '(0.90 + random() * 0.20)');
    n := replace(n, '(0.85 + random() * 0.3)', '(0.90 + random() * 0.20)');
    if position('atk_luck' in n) = 0 and position('insert into battles' in n) > 0 then
      n := regexp_replace(n, 'attack_power,(\s*)defense_power,', 'attack_power,\1defense_power, atk_luck, def_luck,', 'g');
      n := replace(n, 'round(ar), round(dr),', 'round(ar), round(dr), round(ar * 100 / greatest(a, 1)), round(dr * 100 / greatest(d, 1)),');
    end if;
    if n <> d then execute n; cnt := cnt + 1; end if;
  end loop;
  raise notice 'عُدّلت % دالة', cnt;
end $$;
select 'تم' as "حظ المعركة",
  (select count(*) from pg_proc where prokind = 'f' and pg_get_functiondef(oid) like '%0.85 + random()%') as "دوال بقيت بالنسبة القديمة";
