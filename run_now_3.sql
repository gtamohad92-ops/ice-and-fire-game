-- شغّل هذا الملف كاملاً مرة واحدة (سوق الجيش + المعارك + مكافأة الدخول)
-- الخطوة 9: سوق الجيش + المعارك + مكافأة الدخول اليومي
-- العملات بالنجوم: 1 أيل = 7 ، 1 قمر = 49 ، 1 تنين ذهبي = 1470

-- الوحدات: السعر والهجوم والدفاع
create table if not exists units (
  code text primary key,
  name_ar text not null,
  price_stars bigint not null,
  attack bigint not null,
  defense bigint not null,
  max_per_player int,            -- null = بلا حد
  sort int not null
);
insert into units (code, name_ar, price_stars, attack, defense, max_per_player, sort) values
  ('peasants',      'الفلاحون المسلحون',        5,        1,       1,       null, 1),
  ('spearmen',      'حملة الرماح',              21,       4,       5,       null, 2),
  ('archers',       'الرماة بالأقواس',          35,       7,       5,       null, 3),
  ('swordsmen',     'المشاة بالسيوف والدروع',   98,       20,      22,      null, 4),
  ('crossbowmen',   'رماة النشاب',              196,      40,      35,      null, 5),
  ('light_cavalry', 'الخيالة الخفيفة',          1470,     300,     250,     null, 6),
  ('knights',       'الفرسان المدرعون',         7350,     1500,    1600,    null, 7),
  ('siege',         'آلات الحصار',              29400,    6000,    1500,    null, 8),
  ('kingsguard',    'حرس الملك (النخبة)',       73500,    15000,   16000,   null, 9),
  ('dragon',        'التنين',                   14700000, 3000000, 3000000, 1,    10)
on conflict (code) do update set name_ar = excluded.name_ar, price_stars = excluded.price_stars,
  attack = excluded.attack, defense = excluded.defense, max_per_player = excluded.max_per_player, sort = excluded.sort;
alter table units enable row level security;
drop policy if exists "units readable" on units;
create policy "units readable" on units for select using (true);
grant select on units to anon, authenticated;

-- شراء وحدات
create or replace function buy_units(p_unit text, p_qty int) returns bigint
language plpgsql security definer set search_path = public as $$
declare u units; cost bigint; have int; bal bigint;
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
  cost := u.price_stars * p_qty;
  select treasury_stars into bal from profiles where id = auth.uid() for update;
  if bal < cost then raise exception 'لا تملك ما يكفي في خزينتك'; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = auth.uid();
  insert into armies (user_id, unit, quantity) values (auth.uid(), p_unit, p_qty)
  on conflict (user_id, unit) do update set quantity = armies.quantity + p_qty;
  return bal - cost;
end $$;
grant execute on function buy_units(text, int) to authenticated;

-- قوة الجيش
create or replace function army_power(p_user uuid, out atk bigint, out def bigint)
language sql security definer stable set search_path = public as $$
  select coalesce(sum(a.quantity * u.attack), 0)::bigint, coalesce(sum(a.quantity * u.defense), 0)::bigint
  from armies a join units u on u.code = a.unit where a.user_id = p_user
$$;

-- سجل المعارك
create table if not exists battles (
  id bigserial primary key,
  attacker_id uuid references profiles(id) on delete cascade,
  defender_id uuid references profiles(id) on delete cascade,
  attacker_name text, defender_name text,
  attacker_won boolean not null,
  attack_power bigint, defense_power bigint,
  loot_stars bigint not null default 0,
  attacker_losses jsonb, defender_losses jsonb,
  created_at timestamptz not null default now()
);
alter table battles enable row level security;
drop policy if exists "own battles" on battles;
create policy "own battles" on battles for select using (auth.uid() in (attacker_id, defender_id) or is_admin());
grant select on battles to authenticated;

-- تطبيق الخسائر على جيش وإرجاع تفاصيلها
create or replace function apply_losses(p_user uuid, p_rate numeric) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; lost int; res jsonb := '{}'::jsonb;
begin
  for r in select a.unit, a.quantity from armies a where a.user_id = p_user and a.quantity > 0 and a.unit <> 'dragon' for update loop
    lost := floor(r.quantity * p_rate);
    if lost > 0 then
      update armies set quantity = quantity - lost where user_id = p_user and unit = r.unit;
      res := res || jsonb_build_object(r.unit, lost);
    end if;
  end loop;
  return res;
end $$;
revoke execute on function apply_losses(uuid, numeric) from public, anon, authenticated;

-- الهجوم
create or replace function attack_player(p_target uuid) returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; tgt profiles; a bigint; d bigint; ar numeric; dr numeric; ratio numeric;
        won boolean; loot bigint := 0; al jsonb; dl jsonb; cost constant bigint := 14; bid bigint;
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
    al := apply_losses(me.id, 0.15 * ratio);
    dl := apply_losses(tgt.id, 0.15 + 0.15 * ratio);
  else
    al := apply_losses(me.id, 0.15 + 0.15 * ratio);
    dl := apply_losses(tgt.id, 0.15 * ratio);
  end if;

  insert into battles (attacker_id, defender_id, attacker_name, defender_name, attacker_won,
                       attack_power, defense_power, loot_stars, attacker_losses, defender_losses)
  values (me.id, tgt.id, me.username, tgt.username, won, round(ar), round(dr), loot, al, dl)
  returning id into bid;

  return json_build_object('id', bid, 'won', won, 'loot', loot, 'attacker_losses', al, 'defender_losses', dl,
                           'attack', round(ar), 'defense', round(dr));
end $$;
grant execute on function attack_player(uuid) to authenticated;

-- قائمة الأهداف: اللاعبون مع قوة دفاعهم التقريبية
create or replace function battle_targets() returns table(id uuid, username text, family text, region text, defense bigint, protected boolean)
language sql security definer stable set search_path = public as $$
  select p.id, p.username, f.name_ar, f.region,
         (round((army_power(p.id)).def / 10.0) * 10)::bigint,
         p.created_at > now() - interval '3 days'
  from profiles p left join families f on f.code = p.family_code
  where not p.is_admin and p.id <> auth.uid()
    and p.family_code is distinct from (select family_code from profiles where id = auth.uid())
  order by 5 desc
  limit 200
$$;
grant execute on function battle_targets() to authenticated;

-- مكافأة الدخول اليومي: 10 أيائل يومياً، واليوم السابع 2 قمر، وفوات يوم يعيد العدّ
create or replace function claim_daily() returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; streak int; reward bigint;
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
  update profiles set treasury_stars = treasury_stars + reward, login_streak = streak, last_login_bonus = now() where id = me.id;
  return json_build_object('ok', true, 'reward', reward, 'streak', streak);
end $$;
grant execute on function claim_daily() to authenticated;

-- اللاعب يقرأ جيشه فقط (جيوش الآخرين سرية)
drop policy if exists "armies readable" on armies;
drop policy if exists "own army readable" on armies;
create policy "own army readable" on armies for select using (user_id = auth.uid() or is_admin());
