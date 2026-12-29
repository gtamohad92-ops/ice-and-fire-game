-- الملك وعائلته:
-- 1) يكون سيد عائلته إذا كان الأكثر نفوذاً فيها (ولا يكون سيد مملكة كما هو)
-- 2) يحمي معقل عائلته الأصلي وحده، ويُسمّى «المقر الملكي»، ولا يحمي القلاع التي ضمّتها العائلة
-- 3) يدعم جيش مملكته في حرب الممالك بجنوده، وجنوده هدية ملكية لا تعود

-- (1) سيادة العائلة: تُرفع استثناءات الملك من سادة العائلات فقط
do $$
declare d text := pg_get_functiondef('public.refresh_region_lords()'::regprocedure); n text;
begin
  n := replace(d, 'where p.family_code = o.family_code and not p.banned and p.id is distinct from king_id()', 'where p.family_code = o.family_code and not p.banned');
  n := regexp_replace(n, '(family_head_bans b where b\.user_id = p\.id\)) and p\.id is distinct from king_id\(\)(\s*order by p\.family_code)', '\1\2');
  if n = d then raise notice 'سيادة العائلة: لا استثناء للملك أصلاً'; else execute n; end if;
end $$;

-- (2) الملك يحمي معقل عائلته الأصلي وحده
create or replace function king_seat_ok(p_castle int, p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from castles c join profiles p on p.id = p_user
    where c.id = p_castle and c.home_family = p.family_code and castle_is_seat(c.id)) $$;

create or replace function castles_no_king() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.holder_id is not null and new.holder_id is distinct from old.holder_id and new.holder_id = king_id() and not king_seat_ok(new.id, new.holder_id) then
    raise exception 'لا يحمي الملك إلا معقل عائلته الأصلي، فيكون مقره الملكي';
  end if;
  return new;
end $$;

-- عند التتويج: يترك الملك كل قلعة إلا معقل عائلته الأصلي
create or replace function king_vacate() returns void
language plpgsql security definer set search_path = public as $$
declare kid uuid := king_id(); c record; g text;
begin
  if kid is null then return; end if;
  select gender into g from profiles where id = kid;
  for c in select id, name_ar from castles where holder_id = kid and not king_seat_ok(id, kid) loop
    update castles set holder_id = null where id = c.id;
    perform maester_letter(kid, 'لأن' || case when g = 'f' then 'كِ الملكة لا تحمين إلا معقل عائلتكِ الأصلي، فتركتِ' else 'ك الملك لا تحمي إلا معقل عائلتك الأصلي، فتركتَ' end ||
      ' حماية ' || c.name_ar || '، وعادت إلى حرس عائلتها حتى يعيّن سيد العائلة حامياً لها.');
    insert into news (body, kind) values (c.name_ar || ' عادت إلى حرس العائلة بعد تتويج حاميها', 'castle');
  end loop;
end $$;

-- إذا صار المعقل مقراً ملكياً يُعلن في الشريط
create or replace function castles_royal_news() returns trigger language plpgsql security definer set search_path = public as $$
declare g text;
begin
  if new.holder_id is not null and new.holder_id is distinct from old.holder_id and new.holder_id = king_id() then
    select gender into g from profiles where id = new.holder_id;
    insert into news (body, kind) values (case when g = 'f' then 'اتخذت الملكة ' else 'اتخذ الملك ' end || new.name_ar || ' مقراً ملكياً', 'maester');
  end if;
  return new;
end $$;
drop trigger if exists trg_castles_royal_news on castles;
create trigger trg_castles_royal_news after update of holder_id on castles for each row execute function castles_royal_news();

-- (3) الملك يدعم جيش مملكته بجنوده، ولا تعود
alter table kw_donations add column if not exists no_return boolean not null default false;

do $$
declare d text := pg_get_functiondef('public.kw_my_recruit()'::regprocedure); n text;
begin
  n := replace(d, 'if s.id is null or me.id is null or me.id = king_id() then return null; end if;', 'if s.id is null or me.id is null then return null; end if;');
  n := replace(n, '  if not in_alliance(me.id) then return null; end if;', '  if not in_alliance(me.id) and me.id is distinct from king_id() then return null; end if;');
  n := replace(n, 'return json_build_object(''region'', rg, ''until'', k.recruit_until,', 'return json_build_object(''region'', rg, ''until'', k.recruit_until, ''royal'', me.id = king_id(),');
  if position('''royal''' in n) = 0 then raise exception 'لم يُعثر على موضع التعديل في kw_my_recruit'; end if;
  if n <> d then execute n; end if;
end $$;

do $$
declare d text := pg_get_functiondef('public.kw_donate(text,integer)'::regprocedure); n text;
begin
  if position('no_return' in d) > 0 then return; end if;
  n := replace(d, 'insert into kw_donations (season_id, region, user_id, family_code, unit, qty) values (s.id, r ->> ''region'', me.id, me.family_code, p_unit, p_qty);',
    'insert into kw_donations (season_id, region, user_id, family_code, unit, qty, no_return) values (s.id, r ->> ''region'', me.id, me.family_code, p_unit, p_qty, me.id = king_id());');
  if n = d then raise exception 'لم يُعثر على موضع التعديل في kw_donate'; end if;
  execute n;
end $$;

do $$
declare d text := pg_get_functiondef('public.kw_return(bigint)'::regprocedure); n text;
begin
  if position('no_return' in d) > 0 then return; end if;
  n := replace(d, 'from kw_donations where season_id = p_season and not returned group by user_id, unit', 'from kw_donations where season_id = p_season and not returned and not no_return group by user_id, unit');
  if n = d then raise exception 'لم يُعثر على موضع التعديل في kw_return'; end if;
  execute n;
end $$;

do $$
declare d text := pg_get_functiondef('public.kw_close(bigint,boolean)'::regprocedure); n text;
begin
  if position('no_return' in d) > 0 then return; end if;
  n := replace(d, 'from kw_donations where season_id = p_season and not returned and qty > lost loop', 'from kw_donations where season_id = p_season and not returned and not no_return and qty > lost loop');
  if n = d then raise exception 'لم يُعثر على موضع التعديل في kw_close'; end if;
  execute n;
end $$;

-- يُطبّق الآن
select refresh_region_lords();
select 'تم' as "الملك وعائلته";
