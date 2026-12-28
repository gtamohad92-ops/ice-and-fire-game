-- التجارة مع إيسوس: سفينة يشتريها اللاعب، ورحلات إلى أربع مدن، وخطر القراصنة والحراس
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('essos_on', 1, 'التجارة مع إيسوس مفعّلة (1 نعم، 0 لا)', 'essos', 1, 0, 1),
  ('essos_ship_price', 490, 'ثمن السفينة (نجوم)', 'essos', 2, 0, 1000000),
  ('essos_min_load', 10, 'أقل حمولة للرحلة (عدد الموارد)', 'essos', 3, 1, 10000),
  ('essos_guard_per', 10, 'كل كم جندي حارس ينقص الخطر', 'essos', 4, 1, 1000),
  ('essos_guard_cut', 2, 'كم ينقص الخطر (%) عن كل دفعة حراس', 'essos', 5, 0, 100),
  ('essos_loss_pct', 50, 'ما يُفقد من الحمولة عند هجوم القراصنة (%)', 'essos', 6, 0, 100),
  ('essos_braavos_hours', 6, 'براڤوس: مدة الرحلة (ساعات)', 'essos', 10, 1, 240),
  ('essos_braavos_profit', 20, 'براڤوس: الربح (%)', 'essos', 11, 0, 1000),
  ('essos_braavos_risk', 10, 'براڤوس: خطر القراصنة (%)', 'essos', 12, 0, 100),
  ('essos_braavos_inf', 2, 'براڤوس: النفوذ عند العودة سالمة', 'essos', 13, 0, 1000),
  ('essos_volantis_hours', 12, 'ڤولانتيس: مدة الرحلة (ساعات)', 'essos', 20, 1, 240),
  ('essos_volantis_profit', 45, 'ڤولانتيس: الربح (%)', 'essos', 21, 0, 1000),
  ('essos_volantis_risk', 20, 'ڤولانتيس: خطر القراصنة (%)', 'essos', 22, 0, 100),
  ('essos_volantis_inf', 4, 'ڤولانتيس: النفوذ عند العودة سالمة', 'essos', 23, 0, 1000),
  ('essos_meereen_hours', 24, 'ميرين: مدة الرحلة (ساعات)', 'essos', 30, 1, 240),
  ('essos_meereen_profit', 100, 'ميرين: الربح (%)', 'essos', 31, 0, 1000),
  ('essos_meereen_risk', 30, 'ميرين: خطر القراصنة (%)', 'essos', 32, 0, 100),
  ('essos_meereen_inf', 8, 'ميرين: النفوذ عند العودة سالمة', 'essos', 33, 0, 1000),
  ('essos_asshai_hours', 48, 'آشاي: مدة الرحلة (ساعات)', 'essos', 40, 1, 240),
  ('essos_asshai_profit', 200, 'آشاي: الربح (%)', 'essos', 41, 0, 1000),
  ('essos_asshai_risk', 45, 'آشاي: خطر القراصنة (%)', 'essos', 42, 0, 100),
  ('essos_asshai_inf', 15, 'آشاي: النفوذ عند العودة سالمة', 'essos', 43, 0, 1000)
on conflict (key) do nothing;

create table if not exists essos_ships (user_id uuid primary key references profiles(id) on delete cascade, name text not null,
  trips int not null default 0, safe int not null default 0, created_at timestamptz not null default now());
alter table essos_ships enable row level security;
revoke all on essos_ships from anon, authenticated;

create table if not exists essos_voyages (id bigserial primary key, user_id uuid not null references profiles(id) on delete cascade, ship text not null, city text not null,
  cargo jsonb not null, guards jsonb not null default '{}'::jsonb, guard_n int not null default 0, value bigint not null, profit int not null, risk numeric not null,
  depart_at timestamptz not null default now(), arrive_at timestamptz not null, status text not null default 'sailing' check (status in ('sailing','safe','raided')),
  payout bigint not null default 0, inf int not null default 0, resolved_at timestamptz);
create index if not exists essos_voyages_s on essos_voyages (status, arrive_at);
create index if not exists essos_voyages_u on essos_voyages (user_id, id desc);
alter table essos_voyages enable row level security;
revoke all on essos_voyages from anon, authenticated;

create or replace function essos_city_name(c text) returns text language sql immutable as $$
  select case c when 'braavos' then 'براڤوس' when 'volantis' then 'ڤولانتيس' when 'meereen' then 'ميرين' when 'asshai' then 'آشاي' end $$;

-- إنهاء الرحلات التي وصلت
create or replace function essos_resolve(p_user uuid default null) returns void language plpgsql security definer set search_path = public as $$
declare v essos_voyages; ok boolean; vpay bigint; vinf int; k text; q int; lost jsonb := '{}'::jsonb; back jsonb;
begin
  for v in select * from essos_voyages where status = 'sailing' and arrive_at <= now() and (p_user is null or user_id = p_user) order by id for update skip locked loop
    ok := random() * 100 >= v.risk;
    if ok then
      vpay := round(v.value * (100 + v.profit) / 100.0)::bigint;
      vinf := coalesce(gs('essos_' || v.city || '_inf'), 0)::int;
    else
      vpay := round(v.value * (100 - gs('essos_loss_pct')) / 100.0 * (100 + v.profit) / 100.0)::bigint;
      vinf := 0;
    end if;
    if vpay > 0 then update profiles set treasury_stars = treasury_stars + vpay where id = v.user_id; end if;
    if vinf > 0 and not coalesce((select is_admin or banned from profiles where id = v.user_id), true) then
      perform inf_tag('essos', essos_city_name(v.city)); update profiles set influence = influence + vinf where id = v.user_id;
    end if;
    for k, q in select key, value::int from jsonb_each_text(v.guards) loop
      if q > 0 then
        update armies set quantity = quantity + q where user_id = v.user_id and unit = k;
        if not found then insert into armies (user_id, unit, quantity) values (v.user_id, k, q); end if;
      end if;
    end loop;
    update essos_voyages set status = case when ok then 'safe' else 'raided' end, payout = vpay, inf = vinf, resolved_at = now() where id = v.id;
    update essos_ships set trips = trips + 1, safe = essos_ships.safe + case when ok then 1 else 0 end where user_id = v.user_id;
    perform maester_letter(v.user_id, '§essos:' || json_build_object('k', case when ok then 'safe' else 'raided' end, 'ship', v.ship, 'city', v.city,
      'city_ar', essos_city_name(v.city), 'stars', vpay, 'value', v.value, 'cargo', v.cargo, 'guards', v.guard_n, 'loss', case when ok then 0 else gs('essos_loss_pct') end)::text);
  end loop;
end $$;

create or replace function essos_info() returns json language plpgsql security definer set search_path = public as $$
declare me profiles; sh essos_ships;
begin
  select * into me from profiles where id = auth.uid();
  if not found then return null; end if;
  perform essos_resolve(me.id);
  select * into sh from essos_ships where user_id = me.id;
  return json_build_object('on', gs('essos_on') = 1, 'price', gs('essos_ship_price'), 'treasury', (select treasury_stars from profiles where id = me.id),
    'ship', case when sh.user_id is null then null else json_build_object('name', sh.name, 'trips', sh.trips, 'safe', sh.safe) end,
    'min_load', gs('essos_min_load'), 'guard_per', gs('essos_guard_per'), 'guard_cut', gs('essos_guard_cut'), 'loss', gs('essos_loss_pct'),
    'cities', (select json_agg(json_build_object('code', c, 'name', essos_city_name(c), 'hours', gs('essos_' || c || '_hours'), 'profit', gs('essos_' || c || '_profit'), 'risk', gs('essos_' || c || '_risk')) order by o)
      from unnest(array['braavos', 'volantis', 'meereen', 'asshai']) with ordinality as x(c, o)),
    'prices', json_build_object('wood', gs('sell_wood'), 'grain', gs('sell_grain'), 'iron', gs('sell_iron'), 'horses', gs('sell_horses')),
    'res', (select json_build_object('wood', coalesce(r.wood, 0), 'grain', coalesce(r.grain, 0), 'iron', coalesce(r.iron, 0), 'horses', coalesce(r.horses, 0)) from (select 1) x left join player_resources r on r.user_id = me.id),
    'army', (select coalesce(json_agg(json_build_object('unit', a.unit, 'name', u.name_ar, 'qty', a.quantity) order by u.sort), '[]'::json) from armies a join units u on u.code = a.unit
      where a.user_id = me.id and a.quantity > 0 and kw_unit_ok(a.unit)),
    'voyage', (select json_build_object('id', v.id, 'city', v.city, 'city_name', essos_city_name(v.city), 'cargo', v.cargo, 'guard_n', v.guard_n, 'value', v.value,
       'profit', v.profit, 'risk', v.risk, 'depart_at', v.depart_at, 'arrive_at', v.arrive_at) from essos_voyages v where v.user_id = me.id and v.status = 'sailing' order by id desc limit 1),
    'log', (select coalesce(json_agg(json_build_object('city_name', essos_city_name(z.city), 'status', z.status, 'payout', z.payout, 'at', z.resolved_at) order by z.id desc), '[]'::json)
      from (select * from essos_voyages where user_id = me.id and status <> 'sailing' order by id desc limit 8) z));
end $$;

create or replace function essos_buy_ship(p_name text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles; pr bigint := gs('essos_ship_price'); nm text;
begin
  perform assert_open();
  if gs('essos_on') <> 1 then raise exception 'التجارة مع إيسوس متوقفة الآن'; end if;
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  if exists (select 1 from essos_ships where user_id = me.id) then raise exception 'تملك سفينة بالفعل'; end if;
  nm := trim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  if char_length(nm) < 3 or char_length(nm) > 30 then raise exception 'اسم السفينة من 3 إلى 30 حرفاً'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(nm)) > 0) then raise exception 'في الاسم كلمة غير مسموحة'; end if;
  if me.treasury_stars < pr then raise exception 'خزينتك لا تكفي'; end if;
  update profiles set treasury_stars = treasury_stars - pr where id = me.id;
  insert into essos_ships (user_id, name) values (me.id, nm);
end $$;

create or replace function essos_sail(p_city text, p_wood int, p_grain int, p_iron int, p_horses int, p_guards jsonb default '{}'::jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; sh essos_ships; r player_resources; w int := greatest(coalesce(p_wood, 0), 0); g int := greatest(coalesce(p_grain, 0), 0);
  i int := greatest(coalesce(p_iron, 0), 0); h int := greatest(coalesce(p_horses, 0), 0); val bigint; gn int := 0; k text; q int; have int; gj jsonb := '{}'::jsonb;
  rk numeric; arr timestamptz; nid bigint;
begin
  perform assert_open();
  if gs('essos_on') <> 1 then raise exception 'التجارة مع إيسوس متوقفة الآن'; end if;
  if p_city not in ('braavos', 'volantis', 'meereen', 'asshai') then raise exception 'اختر مدينة'; end if;
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  select * into sh from essos_ships where user_id = me.id;
  if not found then raise exception 'اشترِ سفينة أولاً'; end if;
  perform essos_resolve(me.id);
  if exists (select 1 from essos_voyages where user_id = me.id and status = 'sailing') then raise exception 'سفينتك في البحر الآن، فانتظر عودتها'; end if;
  if w + g + i + h < gs('essos_min_load') then raise exception 'أقل حمولة % من الموارد', gs('essos_min_load')::int; end if;
  select * into r from player_resources where user_id = me.id for update;
  if coalesce(r.wood, 0) < w or coalesce(r.grain, 0) < g or coalesce(r.iron, 0) < i or coalesce(r.horses, 0) < h then raise exception 'لا تملك هذه الكمية من الموارد'; end if;
  for k, q in select key, value::int from jsonb_each_text(coalesce(p_guards, '{}'::jsonb)) loop
    if q is null or q <= 0 then continue; end if;
    if not kw_unit_ok(k) or not exists (select 1 from units where code = k) then raise exception 'هذه الوحدة لا تحرس السفن'; end if;
    select quantity into have from armies where user_id = me.id and unit = k for update;
    if coalesce(have, 0) < q then raise exception 'لا تملك هذا العدد من الجنود'; end if;
    update armies set quantity = quantity - q where user_id = me.id and unit = k;
    gj := gj || jsonb_build_object(k, q); gn := gn + q;
  end loop;
  perform add_resources(me.id, -w, -i, -g, -h);
  val := (w * gs('sell_wood') + g * gs('sell_grain') + i * gs('sell_iron') + h * gs('sell_horses'))::bigint;
  rk := greatest(0, gs('essos_' || p_city || '_risk') - floor(gn / gs('essos_guard_per')) * gs('essos_guard_cut'));
  arr := now() + make_interval(hours => gs('essos_' || p_city || '_hours')::int);
  insert into essos_voyages (user_id, ship, city, cargo, guards, guard_n, value, profit, risk, arrive_at)
    values (me.id, sh.name, p_city, jsonb_build_object('wood', w, 'grain', g, 'iron', i, 'horses', h), gj, gn, val, gs('essos_' || p_city || '_profit')::int, rk, arr)
    returning id into nid;
  return json_build_object('id', nid, 'arrive_at', arr, 'value', val, 'risk', rk);
end $$;

grant execute on function essos_info(), essos_buy_ship(text), essos_sail(text, int, int, int, int, jsonb) to authenticated;
revoke execute on function essos_resolve(uuid) from public, anon, authenticated;

create or replace function admin_essos() returns json language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  perform essos_resolve(null);
  return json_build_object(
    'sailing', (select coalesce(json_agg(json_build_object('id', v.id, 'user_id', v.user_id, 'username', p.username, 'family_code', p.family_code, 'ship', v.ship, 'city_name', essos_city_name(v.city),
       'cargo', v.cargo, 'guard_n', v.guard_n, 'value', v.value, 'risk', v.risk, 'arrive_at', v.arrive_at) order by v.arrive_at), '[]'::json)
       from essos_voyages v join profiles p on p.id = v.user_id where v.status = 'sailing'),
    'log', (select coalesce(json_agg(json_build_object('id', z.id, 'user_id', z.user_id, 'username', z.username, 'family_code', z.family_code, 'ship', z.ship, 'city_name', essos_city_name(z.city),
       'status', z.status, 'payout', z.payout, 'inf', z.inf, 'value', z.value, 'guard_n', z.guard_n, 'at', z.resolved_at) order by z.id desc), '[]'::json)
       from (select v.*, p.username, p.family_code from essos_voyages v join profiles p on p.id = v.user_id where v.status <> 'sailing' order by v.id desc limit 100) z),
    'stats', json_build_object('ships', (select count(*) from essos_ships),
       'today', (select count(*) from essos_voyages where depart_at >= (muscat_today()::timestamp at time zone 'Asia/Muscat')),
       'stars', (select coalesce(sum(payout - value), 0) from essos_voyages where status <> 'sailing'),
       'raided', (select count(*) from essos_voyages where status = 'raided'),
       'safe', (select count(*) from essos_voyages where status = 'safe'),
       'top', (select essos_city_name(city) from essos_voyages group by city order by count(*) desc limit 1)));
end $$;
grant execute on function admin_essos() to authenticated;

-- إنهاء الرحلات تلقائياً كل 5 دقائق
do $$ declare src text;
begin
  src := pg_get_functiondef('public.system_tick()'::regprocedure);
  if position('essos_resolve' in src) = 0 then
    src := regexp_replace(src, 'end\s*\$function\$\s*$', '  begin perform essos_resolve(null); exception when others then insert into auto_event_errors (step, err) values (''essos_resolve'', sqlerrm); end;' || E'\n' || 'end $function$');
    if position('essos_resolve' in src) = 0 then raise exception 'لم يُعثر على موضع التحديث التلقائي'; end if;
    execute src;
  end if;
end $$;

select (select count(*) from game_settings where grp = 'essos') as "إعدادات التجارة",
  case when position('essos_resolve' in pg_get_functiondef('public.system_tick()'::regprocedure)) > 0 then 'تم' else 'لا' end as "الإنهاء التلقائي";
