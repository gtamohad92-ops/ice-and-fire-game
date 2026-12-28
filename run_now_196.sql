-- الجماعات المرتزقة: يطلقها المايستر على من يشاء، ويصل للهدف تقرير استكشاف قبل الهجوم بنصف ساعة
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('merc_warn_minutes', 30, 'مهلة تقرير الاستكشاف قبل الهجوم (دقائق)', 'merc', 1, 1, 1440),
  ('merc_win_army_pct', 20, 'إن انتصرت الجماعة: يخسر الهدف من جنوده (%)', 'merc', 2, 0, 100),
  ('merc_win_inf', 30, 'إن انتصرت الجماعة: يخسر الهدف من نفوذه', 'merc', 3, 0, 100000),
  ('merc_win_res_pct', 20, 'إن انتصرت الجماعة: يخسر الهدف من موارده (%)', 'merc', 4, 0, 100),
  ('merc_lose_army_pct', 5, 'إن هُزمت الجماعة: يخسر الهدف من جنوده (%)', 'merc', 5, 0, 100),
  ('merc_lose_inf', 10, 'إن هُزمت الجماعة: يخسر الهدف من نفوذه', 'merc', 6, 0, 100000),
  ('merc_lose_res_pct', 5, 'إن هُزمت الجماعة: يخسر الهدف من موارده (%)', 'merc', 7, 0, 100),
  ('merc_weak_hours', 24, 'القلعة التي تهزمها الجماعة يضعف حرسها كم ساعة', 'merc', 8, 0, 720),
  ('merc_weak_pct', 50, 'كم يضعف حرس القلعة بعد هزيمتها أمام الجماعة (%)', 'merc', 9, 0, 100)
on conflict (key) do nothing;

create table if not exists merc_groups (id serial primary key, name text not null unique, image text not null, lose_image text,
  created_at timestamptz not null default now());
alter table merc_groups enable row level security;
revoke all on merc_groups from anon, authenticated;
insert into merc_groups (name, image, lose_image) values ('الجماعة الذهبية', 'art/merc/golden_company.webp', 'art/merc/golden_company_lose.webp')
on conflict (name) do nothing;

create table if not exists merc_attacks (id bigserial primary key, group_id int not null references merc_groups(id) on delete cascade,
  target uuid not null references profiles(id) on delete cascade, castle_id int, units jsonb not null, atk bigint not null,
  launch_at timestamptz not null default now(), strike_at timestamptz not null,
  status text not null default 'coming' check (status in ('coming', 'won', 'lost', 'cancelled')),
  def bigint, atk_luck numeric, def_luck numeric, losses jsonb, resolved_at timestamptz);
create index if not exists merc_attacks_s on merc_attacks (status, strike_at);
alter table merc_attacks enable row level security;
revoke all on merc_attacks from anon, authenticated;

alter table castles add column if not exists merc_weak_until timestamptz;

-- حرس القلعة يضعف بعد هزيمتها أمام جماعة مرتزقة
create or replace function castle_guard(p_castle int) returns bigint
language sql stable security definer set search_path = public as $$
  select ((case when castle_is_seat(p_castle) then gs('castle_seat_guard') else gs('castle_guard') end)
    * case when (select merc_weak_until from castles where id = p_castle) > now() then (100 - gs('merc_weak_pct')) / 100.0 else 1 end)::bigint $$;

create or replace function merc_atk(p_units jsonb) returns bigint language sql stable security definer set search_path = public as $$
  select coalesce(sum(greatest(coalesce((p_units ->> u.code)::bigint, 0), 0) * u.attack), 0)::bigint
  from units u where u.code in ('swordsmen', 'spearmen', 'crossbowmen', 'knights') $$;

create or replace function merc_units_ar(p_units jsonb) returns text language sql stable security definer set search_path = public as $$
  select string_agg((p_units ->> u.code) || ' ' || u.name_ar, '، ' order by u.sort) from units u
  where u.code in ('swordsmen', 'spearmen', 'crossbowmen', 'knights') and coalesce((p_units ->> u.code)::bigint, 0) > 0 $$;

-- دفاع الهدف: جيش اللاعب، أو دفاع القلعة إن كان الهجوم على قلعة
create or replace function merc_target_def(p_target uuid, p_castle int) returns bigint language sql stable security definer set search_path = public as $$
  select case when p_castle is not null then castle_defense(p_castle) else (army_power(p_target)).def end $$;

-- حسم الهجمات التي حان وقتها
create or replace function merc_resolve() returns void language plpgsql security definer set search_path = public as $$
declare a merc_attacks; g merc_groups; d bigint; la numeric; ld numeric; won boolean; apct numeric; rpct numeric; inf bigint;
  r record; lost_units jsonb; lost_res jsonb; rs player_resources; n int; dinf bigint; cn text; p profiles; tgt uuid;
begin
  for a in select * from merc_attacks where status = 'coming' and strike_at <= now() order by id for update skip locked loop
    select * into g from merc_groups where id = a.group_id;
    -- القلعة: يتلقى الهجوم حاميها وقت الهجوم، فإن لم يكن لها حامٍ ضعفت وحدها
    tgt := case when a.castle_id is not null then (select holder_id from castles where id = a.castle_id) else a.target end;
    p := null;
    if tgt is not null then select * into p from profiles where id = tgt; end if;
    d := merc_target_def(coalesce(tgt, a.target), a.castle_id);
    la := 0.9 + random() * 0.2; ld := 0.9 + random() * 0.2;
    won := a.atk * la > d * ld;
    apct := case when won then gs('merc_win_army_pct') else gs('merc_lose_army_pct') end;
    rpct := case when won then gs('merc_win_res_pct') else gs('merc_lose_res_pct') end;
    inf := case when won then gs('merc_win_inf') else gs('merc_lose_inf') end;
    lost_units := '{}'::jsonb; lost_res := '{}'::jsonb; dinf := 0;
    -- يخسر الهدف (أو حامي القلعة) إلا إن كانت القلعة بلا حامٍ
    if p.id is not null and not coalesce(p.is_admin, false) then
      for r in select ar.unit, ar.quantity from armies ar where ar.user_id = tgt and ar.quantity > 0 and ar.unit not in ('dragon') for update loop
        n := floor(r.quantity * apct / 100.0)::int;
        if n > 0 then
          update armies set quantity = quantity - n where user_id = tgt and unit = r.unit;
          lost_units := lost_units || jsonb_build_object(r.unit, n);
        end if;
      end loop;
      select * into rs from player_resources where user_id = tgt for update;
      if found then
        lost_res := jsonb_build_object('wood', floor(coalesce(rs.wood, 0) * rpct / 100.0)::int, 'grain', floor(coalesce(rs.grain, 0) * rpct / 100.0)::int,
          'iron', floor(coalesce(rs.iron, 0) * rpct / 100.0)::int, 'horses', floor(coalesce(rs.horses, 0) * rpct / 100.0)::int);
        update player_resources set wood = wood - (lost_res ->> 'wood')::int, grain = grain - (lost_res ->> 'grain')::int,
          iron = iron - (lost_res ->> 'iron')::int, horses = horses - (lost_res ->> 'horses')::int where user_id = tgt;
      end if;
      dinf := least(coalesce(p.influence, 0), inf);
      if dinf > 0 then perform inf_tag('merc', g.name); update profiles set influence = influence - dinf where id = tgt; end if;
    end if;
    if a.castle_id is not null and won and gs('merc_weak_hours') > 0 then
      update castles set merc_weak_until = now() + make_interval(hours => gs('merc_weak_hours')::int) where id = a.castle_id;
    end if;
    select name_ar into cn from castles where id = a.castle_id;
    update merc_attacks set target = coalesce(tgt, a.target), status = case when won then 'won' else 'lost' end, def = d, atk_luck = la, def_luck = ld, resolved_at = now(),
      losses = jsonb_build_object('units', lost_units, 'res', lost_res, 'inf', dinf) where id = a.id;
    if tgt is not null then perform maester_letter(tgt, '§merc:' || json_build_object('k', case when won then 'raid' else 'repel' end, 'group', g.name,
      'img', case when won then 'art/merc/raid_win.webp' else coalesce(g.lose_image, g.image) end, 'castle', cn,
      'units', a.units, 'atk', round(a.atk * la), 'def', round(d * ld), 'lost_units', lost_units, 'lost_res', lost_res, 'lost_inf', dinf > 0,
      'weak', case when a.castle_id is not null and won then gs('merc_weak_hours') end)::text); end if;
  end loop;
end $$;
revoke execute on function merc_resolve() from public, anon, authenticated;

-- المايستر: الجماعات والأهداف والهجمات
create or replace function admin_merc() returns json language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  perform merc_resolve();
  return json_build_object(
    'groups', (select coalesce(json_agg(json_build_object('id', g.id, 'name', g.name, 'image', g.image, 'lose_image', g.lose_image,
       'busy', (select count(*) from merc_attacks m where m.group_id = g.id and m.status = 'coming'),
       'won', (select count(*) from merc_attacks m where m.group_id = g.id and m.status = 'won'),
       'lost', (select count(*) from merc_attacks m where m.group_id = g.id and m.status = 'lost')) order by g.id), '[]'::json) from merc_groups g),
    'units', (select json_agg(json_build_object('code', code, 'name', name_ar, 'attack', attack) order by sort) from units where code in ('swordsmen', 'spearmen', 'crossbowmen', 'knights')),
    'players', (select coalesce(json_agg(json_build_object('id', p.id, 'name', p.username, 'family_code', p.family_code, 'family', f.name_ar, 'region', f.region,
       'def', (army_power(p.id)).def, 'king', p.id = king_id(),
       'busy', exists (select 1 from merc_attacks m where m.target = p.id and m.status = 'coming')) order by p.username), '[]'::json)
       from profiles p left join families f on f.code = p.family_code where not p.is_admin and not p.banned),
    'castles', (select coalesce(json_agg(json_build_object('id', c.id, 'name', c.name_ar, 'region', c.region, 'family_code', c.owner_family, 'holder', c.holder_id,
       'holder_name', h.username, 'def', castle_defense(c.id), 'weak', c.merc_weak_until > now(),
       'busy', exists (select 1 from merc_attacks m where m.castle_id = c.id and m.status = 'coming')) order by c.region, c.name_ar), '[]'::json)
       from castles c left join profiles h on h.id = c.holder_id),
    'coming', (select coalesce(json_agg(json_build_object('id', m.id, 'group', g.name, 'image', g.image, 'target', m.target, 'target_name', p.username, 'family_code', p.family_code,
       'castle', c.name_ar, 'units', m.units, 'atk', m.atk, 'def', merc_target_def(m.target, m.castle_id), 'strike_at', m.strike_at) order by m.strike_at), '[]'::json)
       from merc_attacks m join merc_groups g on g.id = m.group_id join profiles p on p.id = m.target left join castles c on c.id = m.castle_id where m.status = 'coming'),
    'log', (select coalesce(json_agg(json_build_object('id', z.id, 'group', z.gname, 'image', z.image, 'lose_image', z.lose_image, 'target', z.target, 'target_name', z.tname,
       'family_code', z.fc, 'castle', z.cname, 'units', z.units, 'atk', round(z.atk * coalesce(z.atk_luck, 1)), 'def', round(z.def * coalesce(z.def_luck, 1)), 'status', z.status,
       'losses', z.losses, 'at', z.resolved_at) order by z.id desc), '[]'::json)
       from (select m.*, g.name gname, g.image, g.lose_image, p.username tname, p.family_code fc, c.name_ar cname from merc_attacks m join merc_groups g on g.id = m.group_id
             join profiles p on p.id = m.target left join castles c on c.id = m.castle_id where m.status in ('won', 'lost', 'cancelled') order by m.id desc limit 100) z));
end $$;

create or replace function admin_merc_add_group(p_name text, p_image text, p_lose_image text default null) returns int
language plpgsql security definer set search_path = public as $$
declare nid int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if char_length(trim(coalesce(p_name, ''))) < 3 then raise exception 'اسم الجماعة 3 أحرف على الأقل'; end if;
  insert into merc_groups (name, image, lose_image) values (trim(p_name), coalesce(nullif(trim(coalesce(p_image, '')), ''), 'art/merc/golden_company.webp'), nullif(trim(coalesce(p_lose_image, '')), ''))
    returning id into nid;
  return nid;
end $$;

-- إطلاق الجماعة: p_targets قائمة من {"user": "...", "castle": رقم أو null}
create or replace function admin_merc_launch(p_group int, p_targets jsonb, p_units jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare g merc_groups; t jsonb; uid uuid; cid int; atk bigint := merc_atk(p_units); st timestamptz := now() + make_interval(mins => gs('merc_warn_minutes')::int);
  n int := 0; c castles; who profiles;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into g from merc_groups where id = p_group;
  if not found then raise exception 'اختر جماعة'; end if;
  if atk <= 0 then raise exception 'حدد عدد الجنود'; end if;
  if jsonb_typeof(p_targets) <> 'array' or jsonb_array_length(p_targets) = 0 then raise exception 'اختر هدفاً واحداً على الأقل'; end if;
  for t in select * from jsonb_array_elements(p_targets) loop
    cid := nullif(t ->> 'castle', '')::int;
    if cid is not null then
      select * into c from castles where id = cid;
      if not found then raise exception 'القلعة غير موجودة'; end if;
      if c.holder_id is null then raise exception 'قلعة % بلا حامٍ، فلا أحد يتلقى الهجوم', c.name_ar; end if;
      uid := c.holder_id;
    else
      uid := (t ->> 'user')::uuid;
    end if;
    select * into who from profiles where id = uid;
    if not found or who.is_admin then raise exception 'هدف غير صحيح'; end if;
    if exists (select 1 from merc_attacks where status = 'coming' and (target = uid or (cid is not null and castle_id = cid))) then
      raise exception 'على % جماعة في طريقها إليه الآن', who.username; end if;
    insert into merc_attacks (group_id, target, castle_id, units, atk, strike_at) values (g.id, uid, cid, p_units, atk, st);
    perform maester_letter(uid, '§merc:' || json_build_object('k', 'warn', 'group', g.name, 'img', g.image, 'castle', (select name_ar from castles where id = cid),
      'units', p_units, 'strike_at', st)::text);
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function admin_merc_cancel(p_id bigint) returns void language plpgsql security definer set search_path = public as $$
declare a merc_attacks; g merc_groups;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into a from merc_attacks where id = p_id and status = 'coming' for update;
  if not found then raise exception 'الهجوم غير قائم'; end if;
  select * into g from merc_groups where id = a.group_id;
  update merc_attacks set status = 'cancelled', resolved_at = now() where id = p_id;
  perform maester_letter(a.target, '§merc:' || json_build_object('k', 'gone', 'group', g.name, 'img', g.image)::text);
end $$;

-- اللاعب: هل في طريقها إليه جماعة؟
create or replace function merc_check() returns void language plpgsql security definer set search_path = public as $$ begin perform merc_resolve(); end $$;

create or replace function my_merc_threat() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('id', m.id, 'group', g.name, 'img', g.image, 'castle', c.name_ar, 'units', m.units, 'strike_at', m.strike_at) order by m.strike_at), '[]'::json)
  from merc_attacks m join merc_groups g on g.id = m.group_id left join castles c on c.id = m.castle_id
  where m.target = auth.uid() and m.status = 'coming' $$;

grant execute on function admin_merc(), admin_merc_add_group(text, text, text), admin_merc_launch(int, jsonb, jsonb), admin_merc_cancel(bigint), my_merc_threat(), merc_check() to authenticated;

-- الحسم التلقائي كل 5 دقائق
do $$ declare src text;
begin
  src := pg_get_functiondef('public.system_tick()'::regprocedure);
  if position('merc_resolve' in src) = 0 then
    src := regexp_replace(src, 'end\s*\$function\$\s*$', '  begin perform merc_resolve(); exception when others then insert into auto_event_errors (step, err) values (''merc_resolve'', sqlerrm); end;' || E'\n' || 'end $function$');
    if position('merc_resolve' in src) = 0 then raise exception 'لم يُعثر على موضع التحديث التلقائي'; end if;
    execute src;
  end if;
end $$;

select (select count(*) from merc_groups) as "الجماعات", (select count(*) from game_settings where grp = 'merc') as "الإعدادات",
  case when position('merc_resolve' in pg_get_functiondef('public.system_tick()'::regprocedure)) > 0 then 'تم' else 'لا' end as "الحسم التلقائي";
