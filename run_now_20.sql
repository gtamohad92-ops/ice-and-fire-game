-- شغّل هذا الملف كاملاً مرة واحدة (نظام الجواسيس)
-- الخطوة 26: الجواسيس وحراس المراقبة وإخفاء قوة القلاع

-- وحدتان جديدتان في السوق: لا هجوم ولا دفاع
insert into units (code, name_ar, price_stars, attack, defense, max_per_player, sort) values
  ('spies',    'الجواسيس',       14, 0, 0, null, 11),   -- 2 أيل
  ('watchmen', 'حراس المراقبة',  21, 0, 0, 20,   12)    -- 3 أيائل، 20 كحد أقصى
on conflict (code) do update set name_ar = excluded.name_ar, price_stars = excluded.price_stars,
  attack = excluded.attack, defense = excluded.defense, max_per_player = excluded.max_per_player, sort = excluded.sort;
-- الجيش يقبل أي وحدة موجودة في السوق
alter table armies drop constraint if exists armies_unit_check;
alter table armies drop constraint if exists armies_unit_fk;
alter table armies add constraint armies_unit_fk foreign key (unit) references units(code);

-- الجواسيس والحراس لا يموتون في المعارك
create or replace function apply_losses(p_user uuid, p_rate numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; lost int; res jsonb := '{}'::jsonb;
begin
  for r in select a.unit, a.quantity from armies a where a.user_id = p_user and a.quantity > 0
           and a.unit not in ('dragon', 'spies', 'watchmen') for update loop
    lost := floor(r.quantity * p_rate);
    if lost > 0 then
      update armies set quantity = quantity - lost where user_id = p_user and unit = r.unit;
      res := res || jsonb_build_object(r.unit, lost);
    end if;
  end loop;
  return res;
end $$;
revoke execute on function apply_losses(uuid, numeric) from public, anon, authenticated;

-- سجل مهمات التجسس (لا يُقرأ مباشرة، فقط عبر الدوال)
create table if not exists spy_missions (
  id bigserial primary key,
  spy_id uuid references profiles(id) on delete cascade,
  spy_family text,
  castle_id int references castles(id) on delete cascade,
  castle_name text not null,
  holder_id uuid references profiles(id) on delete set null,
  holder_name text,
  sent int not null,
  success boolean not null,
  defense bigint,
  army_low bigint,
  army_high bigint,
  spy_seen boolean not null default false,
  holder_seen boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists spy_missions_spy on spy_missions (spy_id, created_at desc);
create index if not exists spy_missions_holder on spy_missions (holder_id, created_at desc);
alter table spy_missions enable row level security;
revoke all on spy_missions from anon, authenticated;

-- دفاع القلعة كما يراه المهاجم
create or replace function castle_defense(p_castle int) returns bigint
language sql security definer stable set search_path = public as $$
  select case when c.holder_id is null then castle_garrison()
              else (round((army_power(c.holder_id)).def * 1.25 / 10.0) * 10)::bigint end
  from castles c where c.id = p_castle
$$;
revoke execute on function castle_defense(int) from public, anon, authenticated;

-- إرسال الجواسيس
create or replace function spy_castle(p_castle int, p_count int) returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; c castles; h profiles; have int; watch numeric; fails int; chance numeric;
        ok boolean; d bigint; atk bigint; lo bigint; hi bigint; court text;
begin
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  if p_count is null or p_count < 1 or p_count > 5 then raise exception 'ترسل من جاسوس واحد إلى خمسة'; end if;
  select * into c from castles where id = p_castle;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family = me.family_code then raise exception 'هذه القلعة لعائلتك'; end if;
  if (select count(*) from spy_missions where spy_id = me.id and created_at > now() - interval '1 day') >= 3 then
    raise exception 'وصلت إلى الحد اليومي: 3 مهمات تجسس في اليوم';
  end if;
  select coalesce(quantity, 0) into have from armies where user_id = me.id and unit = 'spies' for update;
  if coalesce(have, 0) < p_count then raise exception 'لا تملك هذا العدد من الجواسيس'; end if;

  -- الحراسة: 1 للقلعة بلا سيد، و1 + حراس المراقبة لسيدها
  watch := 1;
  if c.holder_id is not null then
    select * into h from profiles where id = c.holder_id;
    watch := 1 + coalesce((select quantity from armies where user_id = h.id and unit = 'watchmen'), 0);
  end if;
  -- كل فشل اليوم على نفس القلعة يرفع الحراسة 50%
  select count(*) into fails from spy_missions
    where spy_id = me.id and castle_id = c.id and not success and created_at > now() - interval '1 day';
  watch := watch * (1 + 0.5 * fails);

  chance := p_count / (p_count + watch);
  select ph.court into court from player_honors() ph where ph.id = me.id;
  if court in ('سيد الهمسات', 'سيدة الهمسات') then chance := chance + 0.15; end if;
  chance := least(0.90, greatest(0.10, chance));
  ok := random() < chance;

  if ok then
    update armies set quantity = quantity - 1 where user_id = me.id and unit = 'spies';
    d := castle_defense(c.id);
    if h.id is not null then
      atk := (army_power(h.id)).atk;
      lo := (floor(atk * 0.8 / 10.0) * 10)::bigint;
      hi := (ceil(atk * 1.2 / 10.0) * 10)::bigint;
    end if;
  else
    update armies set quantity = quantity - p_count where user_id = me.id and unit = 'spies';
  end if;

  insert into spy_missions (spy_id, spy_family, castle_id, castle_name, holder_id, holder_name, sent, success, defense, army_low, army_high)
  values (me.id, me.family_code, c.id, c.name_ar, h.id, h.username, p_count, ok, d, lo, hi);

  return json_build_object('success', ok, 'castle', c.name_ar, 'lost', case when ok then 1 else p_count end);
end $$;
grant execute on function spy_castle(int, int) to authenticated;

-- تقارير رئيس الجواسيس: مهماتي، والجواسيس الذين أُمسكوا في قلعتي
create or replace function my_spy_reports() returns table(
  id bigint, role text, castle_name text, success boolean, sent int, defense bigint,
  army_low bigint, army_high bigint, holder_name text, spy_family text, created_at timestamptz, live boolean, seen boolean)
language sql security definer stable set search_path = public as $$
  select * from (
    select m.id, 'spy', m.castle_name, m.success, m.sent, m.defense, m.army_low, m.army_high, m.holder_name, null::text,
           m.created_at, m.created_at > now() - interval '1 day', m.spy_seen
    from spy_missions m where m.spy_id = auth.uid()
    union all
    select m.id, 'caught', m.castle_name, m.success, m.sent, null, null, null, null, f.name_ar,
           m.created_at, false, m.holder_seen
    from spy_missions m left join families f on f.code = m.spy_family
    where m.holder_id = auth.uid() and not m.success
  ) x order by created_at desc limit 50
$$;
grant execute on function my_spy_reports() to authenticated;

create or replace function mark_spy_reports_read() returns void
language sql security definer set search_path = public as $$
  update spy_missions set spy_seen = true where spy_id = auth.uid() and not spy_seen;
  update spy_missions set holder_seen = true where holder_id = auth.uid() and not success and not holder_seen;
$$;
grant execute on function mark_spy_reports_read() to authenticated;

-- قائمة القلاع: القوة مخفية إلا لقلاع عائلتك أو قلعة تجسست عليها بنجاح خلال 24 ساعة
drop function if exists castles_list();
create function castles_list() returns table(
  id int, name_ar text, region text, owner_family text, owner_name text, home_name text,
  holder_id uuid, holder_name text, defense bigint, mine boolean, spied_until timestamptz)
language sql security definer stable set search_path = public as $$
  with fam as (select family_code from profiles where id = auth.uid()),
  spied as (select castle_id, max(created_at) + interval '1 day' as until from spy_missions
            where spy_id = auth.uid() and success and created_at > now() - interval '1 day' group by castle_id)
  select c.id, c.name_ar, c.region, c.owner_family, fo.name_ar, fh.name_ar, c.holder_id, p.username,
         case when is_admin() or c.owner_family = (select family_code from fam) or s.until is not null
              then castle_defense(c.id) end,
         c.owner_family = (select family_code from fam),
         s.until
  from castles c
  left join families fo on fo.code = c.owner_family
  left join families fh on fh.code = c.home_family
  left join profiles p on p.id = c.holder_id
  left join spied s on s.castle_id = c.id
  order by c.sort
$$;
grant execute on function castles_list() to anon, authenticated;

select 'تم تجهيز نظام الجواسيس' as "النتيجة";
