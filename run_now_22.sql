-- شغّل هذا الملف كاملاً مرة واحدة (الموارد والتاجر اللايسيني)
-- الخطوة 28: الخشب والحديد والحبوب والخيول، واحتياج الوحدات، والتاجر اللايسيني

-- ===== موارد كل لاعب =====
create table if not exists player_resources (
  user_id uuid primary key references profiles(id) on delete cascade,
  wood int not null default 0 check (wood >= 0),
  iron int not null default 0 check (iron >= 0),
  grain int not null default 0 check (grain >= 0),
  horses int not null default 0 check (horses >= 0),
  like_counter int not null default 0
);
alter table player_resources enable row level security;
revoke all on player_resources from anon, authenticated;

-- يضيف موارد (أو يخصمها بقيم سالبة) ويرفض إن نقص شيء تحت الصفر
create or replace function add_resources(p_user uuid, p_wood int, p_iron int, p_grain int, p_horses int) returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into player_resources (user_id) values (p_user) on conflict (user_id) do nothing;
  update player_resources set wood = wood + p_wood, iron = iron + p_iron,
         grain = grain + p_grain, horses = horses + p_horses where user_id = p_user;
exception when check_violation then
  raise exception 'لا تملك ما يكفي من الموارد';
end $$;
revoke execute on function add_resources(uuid, int, int, int, int) from public, anon, authenticated;

create or replace function my_resources() returns json
language sql security definer stable set search_path = public as $$
  select json_build_object('wood', coalesce(r.wood,0), 'iron', coalesce(r.iron,0),
                           'grain', coalesce(r.grain,0), 'horses', coalesce(r.horses,0))
  from (select 1) x left join player_resources r on r.user_id = auth.uid()
$$;
grant execute on function my_resources() to authenticated;

-- ===== احتياج كل وحدة (لكل جندي، والكسور تُقرَّب للأعلى عند الشراء) =====
alter table units add column if not exists need_wood numeric not null default 0;
alter table units add column if not exists need_iron numeric not null default 0;
alter table units add column if not exists need_grain numeric not null default 0;
alter table units add column if not exists need_horses numeric not null default 0;
update units set need_wood = v.w, need_iron = v.i, need_grain = v.g, need_horses = v.h
from (values
  ('peasants',      0,    0,    0,    0),
  ('spearmen',      0.2,  0.2,  0,    0),     -- كل 5 = خشب وحديد
  ('archers',       0.2,  0,    0,    0),     -- كل 5 = خشب
  ('swordsmen',     0.2,  0.5,  0,    0),     -- كل 10 = 2 خشب و5 حديد
  ('crossbowmen',   0.5,  0.5,  0,    0),
  ('light_cavalry', 0,    0,    2,    1),
  ('knights',       0,    3,    3,    1),
  ('siege',         10,   5,    0,    0),
  ('kingsguard',    0,    5,    0,    1),
  ('dragon',        0,    0,    50,   0),
  ('spies',         0,    0,    0,    0),
  ('watchmen',      0,    1,    0,    0)
) as v(code, w, i, g, h) where units.code = v.code;

-- ===== الشراء: عملات + موارد =====
create or replace function buy_units(p_unit text, p_qty int) returns bigint
language plpgsql security definer set search_path = public as $$
declare u units; cost bigint; have int; bal bigint; pct int; nw int; ni int; ng int; nh int;
begin
  if auth.uid() is null or is_admin() then raise exception 'غير مسموح'; end if;
  if p_qty is null or p_qty < 1 or p_qty > 100000 then raise exception 'كمية غير صحيحة'; end if;
  select * into u from units where code = p_unit;
  if not found then raise exception 'وحدة غير موجودة'; end if;
  select coalesce(quantity, 0) into have from armies where user_id = auth.uid() and unit = p_unit;
  have := coalesce(have, 0);
  if u.max_per_player is not null and have + p_qty > u.max_per_player then
    raise exception 'لا يمكنك امتلاك أكثر من % من هذه الوحدة', u.max_per_player;
  end if;
  select percent into pct from active_sale();
  cost := ceil(u.price_stars * p_qty * (100 - coalesce(pct, 0)) / 100.0);
  select treasury_stars into bal from profiles where id = auth.uid() for update;
  if bal < cost then raise exception 'لا تملك ما يكفي في خزينتك'; end if;
  nw := ceil(u.need_wood * p_qty); ni := ceil(u.need_iron * p_qty);
  ng := ceil(u.need_grain * p_qty); nh := ceil(u.need_horses * p_qty);
  if nw + ni + ng + nh > 0 then
    perform add_resources(auth.uid(), -nw, -ni, -ng, -nh);
  end if;
  update profiles set treasury_stars = treasury_stars - cost where id = auth.uid();
  insert into armies (user_id, unit, quantity) values (auth.uid(), p_unit, p_qty)
  on conflict (user_id, unit) do update set quantity = armies.quantity + p_qty;
  return bal - cost;
end $$;
grant execute on function buy_units(text, int) to authenticated;

-- ===== مكافأة الدخول: الأيام 1-6: 2 خشب، 1 حديد، 2 حبوب — اليوم السابع: 5 خشب، 3 حديد، 5 حبوب، حصان =====
create or replace function claim_daily() returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; streak int; reward bigint; members int; castles_n int; share bigint := 0;
        rw int; ri int; rg int; rh int;
begin
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then return json_build_object('ok', false); end if;
  if me.last_login_bonus is not null and me.last_login_bonus > now() - interval '24 hours' then
    return json_build_object('ok', false, 'next', me.last_login_bonus + interval '24 hours', 'streak', me.login_streak);
  end if;
  if me.last_login_bonus is null or me.last_login_bonus < now() - interval '48 hours' or me.login_streak >= 7 then
    streak := 1;
  else
    streak := me.login_streak + 1;
  end if;
  reward := case when streak = 7 then 98 else 70 end;
  if streak = 7 then rw := 5; ri := 3; rg := 5; rh := 1; else rw := 2; ri := 1; rg := 2; rh := 0; end if;
  select count(*) into castles_n from castles where owner_family = me.family_code;
  if castles_n > 0 then
    select count(*) into members from profiles where family_code = me.family_code;
    share := floor(castles_n * castle_income() / greatest(members, 1));
  end if;
  update profiles set treasury_stars = treasury_stars + reward + share, login_streak = streak, last_login_bonus = now() where id = me.id;
  perform add_resources(me.id, rw, ri, rg, rh);
  return json_build_object('ok', true, 'reward', reward, 'streak', streak, 'castle_share', share, 'castles', castles_n,
                           'res', json_build_object('wood', rw, 'iron', ri, 'grain', rg, 'horses', rh));
end $$;

-- ===== المقالات: المقبول 3 خشب و2 حديد و3 حبوب — موضوع الأسبوع ضعفها وحصان =====
create or replace function articles_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.reward_stars > 0 or new.influence_total > 0 then
    update profiles set treasury_stars = treasury_stars + new.reward_stars,
                        influence = influence + new.influence_total
    where id = new.author_id;
  end if;
  if new.reward_stars > 0 then
    if new.topic_id is not null then perform add_resources(new.author_id, 6, 4, 6, 1);
    else perform add_resources(new.author_id, 3, 2, 3, 0); end if;
  end if;
  return new;
end $$;

-- ===== الإعجابات: كل 5 إعجابات مكافأة من خارج العائلة = حديد وحبوب =====
create or replace function likes_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare a articles; reader profiles; author profiles; recent int; cnt int;
begin
  select * into a from articles where id = new.article_id for update;
  if a.status <> 'approved' then return new; end if;
  select * into reader from profiles where id = new.user_id;
  select * into author from profiles where id = a.author_id;
  if reader.family_code is not distinct from author.family_code then return new; end if;
  if a.rewarded_likes >= 10 then return new; end if;
  select count(*) into recent from likes l join articles x on x.id = l.article_id
   where l.user_id = new.user_id and x.author_id = a.author_id and l.rewarded
     and l.created_at > now() - interval '7 days';
  if recent >= 3 then return new; end if;

  update likes set rewarded = true where article_id = new.article_id and user_id = new.user_id;
  update articles set rewarded_likes = rewarded_likes + 1, like_reward_stars = like_reward_stars + 7,
                      influence_total = influence_total + 3 where id = a.id;
  update profiles set treasury_stars = treasury_stars + 7, influence = influence + 3 where id = a.author_id;

  insert into player_resources (user_id) values (a.author_id) on conflict (user_id) do nothing;
  update player_resources set like_counter = like_counter + 1 where user_id = a.author_id returning like_counter into cnt;
  if cnt % 5 = 0 then perform add_resources(a.author_id, 0, 1, 1, 0); end if;
  return new;
end $$;

-- ===== المعارك: الفائز يأخذ 10% من موارد المهزوم =====
alter table battles add column if not exists loot_res jsonb;
create or replace function attack_player(p_target uuid) returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; tgt profiles; a bigint; d bigint; ar numeric; dr numeric; ratio numeric;
        won boolean; loot bigint := 0; al jsonb; dl jsonb; cost constant bigint := 14; bid bigint;
        tr player_resources; lw int := 0; li int := 0; lg int := 0; lh int := 0; lres jsonb;
begin
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin then raise exception 'غير مسموح'; end if;
  select * into tgt from profiles where id = p_target for update;
  if not found or tgt.is_admin then raise exception 'لا يمكن مهاجمة هذا الهدف'; end if;
  if tgt.id = me.id then raise exception 'لا يمكنك مهاجمة نفسك'; end if;
  if tgt.family_code = me.family_code then raise exception 'لا يمكنك مهاجمة أحد أفراد عائلتك'; end if;
  if tgt.created_at > now() - interval '3 days' then raise exception 'هذا اللاعب جديد ومحمي لمدة 3 أيام'; end if;
  if (select count(*) from battles where attacker_id = me.id and created_at > now() - interval '1 day') >= 5 then
    raise exception 'وصلت إلى الحد اليومي: 5 هجمات في اليوم';
  end if;
  if exists (select 1 from battles where attacker_id = me.id and defender_id = tgt.id and created_at > now() - interval '1 day') then
    raise exception 'هاجمت هذا اللاعب خلال آخر 24 ساعة';
  end if;
  if me.treasury_stars < cost then raise exception 'تحريك الجيش يكلف 2 أيل، وخزينتك لا تكفي'; end if;

  select (army_power(me.id)).atk into a;
  select (army_power(tgt.id)).def into d;
  if a = 0 then raise exception 'ليس لديك جيش'; end if;

  update profiles set treasury_stars = treasury_stars - cost where id = me.id;

  ar := a * (0.85 + random() * 0.30);
  dr := d * (0.85 + random() * 0.30);
  won := ar > dr;
  ratio := least(ar, dr) / greatest(ar, dr, 1);

  if won then
    loot := floor(tgt.treasury_stars * 0.10);
    update profiles set treasury_stars = treasury_stars - loot where id = tgt.id;
    update profiles set treasury_stars = treasury_stars + loot where id = me.id;
    select * into tr from player_resources where user_id = tgt.id for update;
    if found then
      lw := floor(tr.wood * 0.10); li := floor(tr.iron * 0.10); lg := floor(tr.grain * 0.10); lh := floor(tr.horses * 0.10);
      if lw + li + lg + lh > 0 then
        perform add_resources(tgt.id, -lw, -li, -lg, -lh);
        perform add_resources(me.id, lw, li, lg, lh);
        lres := jsonb_build_object('wood', lw, 'iron', li, 'grain', lg, 'horses', lh);
      end if;
    end if;
    al := apply_losses(me.id, 0.15 * ratio);
    dl := apply_losses(tgt.id, 0.15 + 0.15 * ratio);
  else
    al := apply_losses(me.id, 0.15 + 0.15 * ratio);
    dl := apply_losses(tgt.id, 0.15 * ratio);
  end if;

  insert into battles (attacker_id, defender_id, attacker_name, defender_name, attacker_won,
                       attack_power, defense_power, loot_stars, attacker_losses, defender_losses, loot_res)
  values (me.id, tgt.id, me.username, tgt.username, won, round(ar), round(dr), loot, al, dl, lres)
  returning id into bid;

  return json_build_object('id', bid, 'won', won, 'loot', loot, 'loot_res', lres, 'attacker_losses', al, 'defender_losses', dl,
                           'attack', round(ar), 'defense', round(dr));
end $$;
grant execute on function attack_player(uuid) to authenticated;

-- ===== التاجر اللايسيني: يصل كل جمعة، يبقى يومين، يبيع فقط =====
create table if not exists merchant_visits (
  id bigserial primary key,
  week date not null unique,            -- تاريخ الجمعة
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null
);
alter table merchant_visits enable row level security;
drop policy if exists "visits readable" on merchant_visits;
create policy "visits readable" on merchant_visits for select to authenticated using (true);
grant select on merchant_visits to authenticated;

create table if not exists merchant_buys (
  visit_id bigint references merchant_visits(id) on delete cascade,
  user_id uuid references profiles(id) on delete cascade,
  wood int not null default 0, iron int not null default 0, grain int not null default 0, horses int not null default 0,
  primary key (visit_id, user_id)
);
alter table merchant_buys enable row level security;
revoke all on merchant_buys from anon, authenticated;

-- الأسعار بالنجوم والحد لكل لاعب في الزيارة
create or replace function merchant_offer() returns table(res text, price_stars bigint, max_qty int)
language sql immutable as $$
  values ('wood', 14::bigint, 5), ('grain', 14, 5), ('iron', 28, 3), ('horses', 147, 1)
$$;
grant execute on function merchant_offer() to authenticated;

create or replace function launch_merchant() returns void
language plpgsql security definer set search_path = public as $$
declare d date; dow int; wk date;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  d := (now() at time zone 'Asia/Muscat')::date;
  dow := extract(dow from d);                    -- 5 = الجمعة
  if dow not in (5, 6) then raise exception 'يصل التاجر يوم الجمعة'; end if;
  wk := d - ((dow - 5 + 7) % 7);
  if exists (select 1 from merchant_visits where week = wk) then raise exception 'أُطلق التاجر هذا الأسبوع من قبل'; end if;
  insert into merchant_visits (week, ends_at) values (wk, now() + interval '2 days');
  insert into messages (title, body, sender) values ('وصل التاجر اللايسيني', 'merchant', 'merchant');
  insert into news (body, kind) values ('رست سفينة التاجر اللايسيني على شواطئ الممالك السبع', 'maester');
end $$;
grant execute on function launch_merchant() to authenticated;

-- الزيارة الحالية وما اشتراه اللاعب منها
create or replace function active_merchant() returns json
language sql security definer stable set search_path = public as $$
  select json_build_object('id', v.id, 'ends_at', v.ends_at,
    'bought', json_build_object('wood', coalesce(b.wood,0), 'iron', coalesce(b.iron,0), 'grain', coalesce(b.grain,0), 'horses', coalesce(b.horses,0)))
  from merchant_visits v left join merchant_buys b on b.visit_id = v.id and b.user_id = auth.uid()
  where now() between v.starts_at and v.ends_at
  order by v.id desc limit 1
$$;
grant execute on function active_merchant() to authenticated;

create or replace function buy_from_merchant(p_res text, p_qty int) returns json
language plpgsql security definer set search_path = public as $$
declare v merchant_visits; o record; done int; cost bigint; bal bigint;
begin
  if auth.uid() is null or is_admin() then raise exception 'غير مسموح'; end if;
  select * into v from merchant_visits where now() between starts_at and ends_at order by id desc limit 1;
  if not found then raise exception 'غادر التاجر، ويعود يوم الجمعة'; end if;
  select * into o from merchant_offer() where res = p_res;
  if not found then raise exception 'التاجر لا يبيع هذا'; end if;
  if p_qty is null or p_qty < 1 then raise exception 'كمية غير صحيحة'; end if;
  insert into merchant_buys (visit_id, user_id) values (v.id, auth.uid()) on conflict do nothing;
  execute format('select %I from merchant_buys where visit_id = $1 and user_id = $2 for update', p_res) into done using v.id, auth.uid();
  if done + p_qty > o.max_qty then raise exception 'نصيبك من هذه البضاعة في هذه الزيارة % فقط', o.max_qty; end if;
  cost := o.price_stars * p_qty;
  select treasury_stars into bal from profiles where id = auth.uid() for update;
  if bal < cost then raise exception 'لا تملك ما يكفي في خزينتك'; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = auth.uid();
  execute format('update merchant_buys set %I = %I + $1 where visit_id = $2 and user_id = $3', p_res, p_res) using p_qty, v.id, auth.uid();
  perform add_resources(auth.uid(),
    case when p_res = 'wood' then p_qty else 0 end, case when p_res = 'iron' then p_qty else 0 end,
    case when p_res = 'grain' then p_qty else 0 end, case when p_res = 'horses' then p_qty else 0 end);
  return json_build_object('left', bal - cost);
end $$;
grant execute on function buy_from_merchant(text, int) to authenticated;

select 'تم تجهيز الموارد والتاجر اللايسيني' as "النتيجة";
