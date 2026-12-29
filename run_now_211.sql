-- إصلاح انتصار الملك في الهجوم والحملة: تصير القلعة لعائلته ويحرسها حرس العائلة،
-- إلا إذا كانت معقل عائلته الأصلي فيصير حاميها (المقر الملكي)، ولا يترك مقره الملكي إذا أخذ قلعة أخرى
create or replace function castles_no_king() returns trigger language plpgsql security definer set search_path = public as $$
declare k uuid := king_id(); kf text; seat boolean;
begin
  if new.holder_id is null or new.holder_id is distinct from k or new.holder_id is not distinct from old.holder_id then return new; end if;
  select family_code into kf from profiles where id = k;
  seat := new.home_family is not null and new.home_family = kf and new.owner_family = new.home_family
    and new.id = (select s.id from castles s where s.home_family = new.home_family order by s.sort limit 1);
  if seat then return new; end if;
  if new.owner_family is distinct from old.owner_family then new.holder_id := null; return new; end if;  -- انتصار: القلعة للعائلة بلا حامٍ
  raise exception 'لا يحمي الملك إلا معقل عائلته الأصلي، فيكون مقره الملكي';
end $$;

-- إذا أخذ الملك قلعة لا يترك مقره الملكي
do $$
declare f record; d text; n text; cnt int := 0;
begin
  for f in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
           where s.nspname = 'public' and p.prokind = 'f' and pg_get_functiondef(p.oid) ~ 'update castles set holder_id = null where holder_id = \w+\.id and id <> c\.id'
             and pg_get_functiondef(p.oid) not like '%king_seat_ok(id, %' loop
    d := pg_get_functiondef(f.oid);
    n := regexp_replace(d, 'update castles set holder_id = null where holder_id = (\w+\.id) and id <> c\.id', 'update castles set holder_id = null where holder_id = \1 and id <> c.id and not (\1 = king_id() and king_seat_ok(id, \1))', 'g');
    execute n; cnt := cnt + 1;
  end loop;
  raise notice 'عُدّلت % دالة', cnt;
end $$;

select 'تم' as "انتصار الملك";
