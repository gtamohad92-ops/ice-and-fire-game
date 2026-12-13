-- شغّل هذا الملف كاملاً مرة واحدة (ألقاب سادة المناطق)
-- الخطوة 17: ألقاب سادة المناطق

create table if not exists region_titles (
  region text primary key,
  title_m text not null,
  title_f text not null
);
insert into region_titles (region, title_m, title_f) values
  ('الشمال',        'حامي الشمال',          'حامية الشمال'),
  ('أراضي الثالوث', 'سيد الثالوث',          'سيدة الثالوث'),
  ('أراضي العاصفة', 'سيد أراضي العاصفة',    'سيدة أراضي العاصفة'),
  ('جزر الحديد',    'سيد جزر الحديد',       'سيدة جزر الحديد'),
  ('دورن',          'أمير دورن',            'أميرة دورن'),
  ('أراضي الغرب',   'حامي الغرب',           'حامية الغرب'),
  ('وادي آرن',      'حامي الشرق',           'حامية الشرق'),
  ('منطقة المرعى',  'حامي الجنوب',          'حامية الجنوب'),
  ('أراضي التاج',   'سيد أراضي التاج',      'سيدة أراضي التاج')
on conflict (region) do update set title_m = excluded.title_m, title_f = excluded.title_f;
alter table region_titles enable row level security;
drop policy if exists "region titles readable" on region_titles;
create policy "region titles readable" on region_titles for select using (true);
grant select on region_titles to anon, authenticated;

drop function if exists player_honors();
create or replace function player_honors() returns table(id uuid, court text, lord text, lord_region text, protector boolean)
language sql security definer stable set search_path = public as $$
  with players as (
    select p.id, p.gender, p.influence, p.created_at, p.family_code, f.region,
           (army_power(p.id)).atk + (army_power(p.id)).def as power
    from profiles p left join families f on f.code = p.family_code where not p.is_admin
  ), court as (
    select id, influence, (row_number() over (order by influence desc, created_at))::int as rk from players
  ), lords as (
    select distinct on (region) id, region from players where power > 0 order by region, power desc, created_at
  ), top_family as (
    select code from family_ranking() where rank = 1 and castles > 0
  )
  select p.id,
         (select case when c.influence > 0 then (select case when p.gender = 'f' then t.title_f else t.title_m end from titles t where t.rank = c.rk) end from court c where c.id = p.id),
         (select case when p.gender = 'f' then rt.title_f else rt.title_m end
            from lords l join region_titles rt on rt.region = l.region where l.id = p.id),
         (select l.region from lords l where l.id = p.id),
         p.family_code in (select code from top_family)
  from players p
$$;
grant execute on function player_honors() to anon, authenticated;
