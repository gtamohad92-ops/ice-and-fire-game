-- حرس مقر العائلة أقوى من حرس بقية القلاع، ما دام المقر في يد عائلته
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('castle_seat_guard', 1000, 'دفاع حرس مقر العائلة الرئيسي (ما دام في يد عائلته)', 'war', 51, 0, 1000000)
on conflict (key) do nothing;

create or replace function castle_is_seat(p_castle int) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from castles c where c.id = p_castle and c.home_family is not null and c.owner_family = c.home_family
    and c.id = (select s.id from castles s where s.home_family = c.home_family order by s.sort limit 1)) $$;

create or replace function castle_guard(p_castle int) returns bigint
language sql stable security definer set search_path = public as $$
  select case when castle_is_seat(p_castle) then gs('castle_seat_guard') else gs('castle_guard') end::bigint $$;

do $$
declare f record; d text; n text; cnt int := 0;
begin
  for f in select p.oid, p.proname from pg_proc p join pg_namespace s on s.oid = p.pronamespace
           where s.nspname = 'public' and p.prokind = 'f' and p.proname in ('castle_defense', 'attack_castle_core', 'resolve_campaigns') loop
    d := pg_get_functiondef(f.oid);
    n := replace(d, 'castle_garrison()', 'castle_guard(c.id)');
    if n <> d then execute n; cnt := cnt + 1; end if;
  end loop;
  if cnt = 0 and not exists (select 1 from pg_proc where proname = 'castle_defense' and pg_get_functiondef(oid) like '%castle_guard(c.id)%') then
    raise exception 'لم يُعثر على مواضع التعديل';
  end if;
end $$;
select 'تم' as "حرس المقرات",
  (select string_agg(c.name_ar || ': ' || castle_defense(c.id), '، ' order by c.name_ar) from castles c where castle_is_seat(c.id) and c.holder_id is null) as "مقرات بلا حامٍ ودفاعها";
