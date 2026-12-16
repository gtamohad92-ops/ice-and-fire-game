-- شغّل هذا الملف كاملاً مرة واحدة (نداء حرس الليل)
-- الخطوة 30: نداء حرس الليل، التبرع للجدار، والشتاء الزاحف

create table if not exists watch_calls (
  id bigserial primary key,
  month date not null unique,                  -- أول يوم من الشهر
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null,
  goal int not null,
  status text not null default 'open' check (status in ('open','won','lost')),
  resolved_at timestamptz,
  top_user uuid references profiles(id) on delete set null,
  top_name text
);
alter table watch_calls enable row level security;
drop policy if exists "calls readable" on watch_calls;
create policy "calls readable" on watch_calls for select to authenticated using (true);
grant select on watch_calls to authenticated;

create table if not exists watch_gifts (
  call_id bigint references watch_calls(id) on delete cascade,
  user_id uuid references profiles(id) on delete cascade,
  points int not null default 0,
  primary key (call_id, user_id)
);
alter table watch_gifts enable row level security;
revoke all on watch_gifts from anon, authenticated;

-- الشتاء الزاحف: سبعة أيام بعد سقوط الجدار
create or replace function winter_active() returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from watch_calls where status = 'lost' and resolved_at > now() - interval '7 days')
$$;
grant execute on function winter_active() to authenticated;

-- لا تخفيضات من الخزانة أثناء الشتاء
create or replace function active_sale() returns table(percent int, ends_at timestamptz)
language sql security definer stable set search_path = public as $$
  select s.percent, s.ends_at from market_sales s
  where now() between s.starts_at and s.ends_at and not winter_active()
  order by s.starts_at desc limit 1
$$;
grant execute on function active_sale() to authenticated;

create or replace function launch_sale(p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare d date := (now() at time zone 'Asia/Muscat')::date; s date; pct int; days int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if winter_active() then raise exception 'سقط الجدار، ولا تخفيضات حتى ينتهي الشتاء'; end if;
  if extract(day from d) between 1 and 3 then s := date_trunc('month', d)::date; pct := 15; days := 3;
  elsif extract(day from d) between 15 and 16 then s := (date_trunc('month', d) + interval '14 days')::date; pct := 20; days := 2;
  else raise exception 'لم يحن موعد التخفيض بعد'; end if;
  if exists (select 1 from market_sales where slot = s) then raise exception 'أُطلق هذا التخفيض من قبل'; end if;
  p_body := trim(p_body);
  if char_length(p_body) < 10 then raise exception 'اكتب نص رسالة الخزانة'; end if;
  insert into market_sales (slot, percent, starts_at, ends_at) values (s, pct, now(), now() + make_interval(days => days));
  insert into messages (title, body, sender) values ('تخفيض الخزانة الملكية ' || pct || '%', p_body, 'treasury');
  insert into news (body, kind) values ('الخزانة الملكية: تخفيض أسعار الجنود في السوق ' || pct || '%', 'maester');
end $$;
grant execute on function launch_sale(text) to authenticated;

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
  if winter_active() then cost := ceil(cost * 1.10); end if;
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
  if winter_active() then reward := reward / 2; rw := rw / 2; ri := ri / 2; rg := rg / 2; rh := 0; end if;
  select count(*) into castles_n from castles where owner_family = me.family_code;
  if castles_n > 0 then
    select count(*) into members from profiles where family_code = me.family_code;
    share := floor(castles_n * castle_income() / greatest(members, 1));
  end if;
  update profiles set treasury_stars = treasury_stars + reward + share, login_streak = streak, last_login_bonus = now() where id = me.id;
  perform add_resources(me.id, rw, ri, rg, rh);
  return json_build_object('ok', true, 'reward', reward, 'streak', streak, 'castle_share', share, 'castles', castles_n,
                           'res', json_build_object('wood', rw, 'iron', ri, 'grain', rg, 'horses', rh), 'winter', winter_active());
end $$;

-- قيمة كل تبرع بالأيائل
create or replace function watch_value(p_kind text, p_code text) returns int
language sql stable set search_path = public as $$
  select case
    when p_kind = 'res' then case p_code when 'wood' then 2 when 'grain' then 2 when 'iron' then 4 when 'horses' then 21 end
    else (select greatest(1, ceil(price_stars / 7.0))::int from units where code = p_code
          and code not in ('dragon','spies','watchmen'))
  end
$$;

-- إطلاق النداء: مرة في الشهر، لمدة ثلاثة أيام
create or replace function launch_watch_call() returns void
language plpgsql security definer set search_path = public as $$
declare m date := date_trunc('month', (now() at time zone 'Asia/Muscat')::date)::date; players int; g int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if exists (select 1 from watch_calls where month = m) then raise exception 'أُطلق نداء حرس الليل هذا الشهر من قبل'; end if;
  select count(*) into players from profiles where not is_admin;
  g := greatest(300, players * 40);
  insert into watch_calls (month, ends_at, goal) values (m, now() + interval '3 days', g);
  insert into messages (title, body, sender) values ('نداء حرس الليل',
    'إلى سادة الممالك السبع وسيداتها،' || chr(10) || chr(10) ||
    'الشتاء قادم، والجدار يحتاج رجالاً ومؤناً قبل أن يشتد البرد. نطلب منكم أن ترسلوا إلينا من جنودكم ومواردكم خلال ثلاثة أيام.' || chr(10) || chr(10) ||
    'فإن بلغت عطاياكم ما يحتاجه الجدار، صمد في وجه الشتاء، وكافأنا كل من أعان. وإن لم تبلغ، عبر الهمج جنوباً، ونال البرد من الممالك السبع جميعاً.' || chr(10) || chr(10) ||
    'القائد الأعلى لحرس الليل', 'watch');
  insert into news (body, kind) values ('نداء من الجدار: حرس الليل يطلب الرجال والمؤن قبل الشتاء', 'maester');
end $$;
grant execute on function launch_watch_call() to authenticated;

-- حسم النداء بعد انتهاء مدته (يُستدعى تلقائياً عند فتح اللعبة)
create or replace function resolve_watch_call() returns void
language plpgsql security definer set search_path = public as $$
declare c watch_calls; total int; topu uuid; topn text;
begin
  select * into c from watch_calls where status = 'open' and ends_at <= now() order by id limit 1 for update skip locked;
  if not found then return; end if;
  select coalesce(sum(points), 0) into total from watch_gifts where call_id = c.id;
  if total >= c.goal then
    select g.user_id, p.username into topu, topn from watch_gifts g join profiles p on p.id = g.user_id
      where g.call_id = c.id order by g.points desc limit 1;
    update profiles p set treasury_stars = treasury_stars + 49, influence = influence + 10
      from watch_gifts g where g.call_id = c.id and g.user_id = p.id and g.points > 0;
    update profiles set influence = influence + 30 where id = topu;
    update watch_calls set status = 'won', resolved_at = now(), top_user = topu, top_name = topn where id = c.id;
    insert into messages (title, body, sender) values ('شكر من حرس الليل',
      'إلى سادة الممالك السبع وسيداتها،' || chr(10) || chr(10) ||
      'بلغت عطاياكم ما يحتاجه الجدار، وصمد في وجه الشتاء. ولكل من أعان هدية من حرس الليل.' || chr(10) || chr(10) ||
      'ويحمل ' || coalesce(topn, '') || ' لقب «صديق حرس الليل» حتى النداء القادم، فقد كان أكثركم عطاءً.' || chr(10) || chr(10) ||
      'القائد الأعلى لحرس الليل', 'watch');
    insert into news (body, kind) values ('صمد الجدار بعطايا الممالك السبع، و' || coalesce(topn, '') || ' صديق حرس الليل', 'maester');
  else
    update watch_calls set status = 'lost', resolved_at = now() where id = c.id;
    insert into messages (title, body, sender) values ('سقط الجدار',
      'إلى سادة الممالك السبع وسيداتها،' || chr(10) || chr(10) ||
      'لم تبلغ عطاياكم ما يحتاجه الجدار، فعبر الهمج جنوباً، والبرد يزحف على الممالك السبع.' || chr(10) || chr(10) ||
      'لسبعة أيام تنقص مكافأة الدخول، وترتفع أسعار السوق، ولا تخفيضات من الخزانة الملكية.' || chr(10) || chr(10) ||
      'القائد الأعلى لحرس الليل', 'watch');
    insert into news (body, kind) values ('سقط الجدار، والشتاء يزحف جنوباً على الممالك السبع', 'maester');
  end if;
end $$;
grant execute on function resolve_watch_call() to authenticated;

-- حالة النداء للاعب وللمايستر
create or replace function watch_state() returns json
language plpgsql security definer set search_path = public as $$
declare c watch_calls; total int; mine int; friend uuid; fname text;
begin
  perform resolve_watch_call();
  select * into c from watch_calls order by id desc limit 1;
  select top_user, top_name into friend, fname from watch_calls where status = 'won' order by id desc limit 1;
  if c.id is not null then
    select coalesce(sum(points), 0) into total from watch_gifts where call_id = c.id;
    select coalesce(points, 0) into mine from watch_gifts where call_id = c.id and user_id = auth.uid();
  end if;
  return json_build_object(
    'call', case when c.id is null then null else json_build_object('id', c.id, 'month', c.month, 'goal', c.goal,
       'total', total, 'mine', coalesce(mine, 0), 'ends_at', c.ends_at, 'status', c.status) end,
    'winter_until', (select max(resolved_at) + interval '7 days' from watch_calls where status = 'lost' and resolved_at > now() - interval '7 days'),
    'friend', friend, 'friend_name', fname);
end $$;
grant execute on function watch_state() to authenticated;

-- التبرع للجدار: جنود أو موارد
create or replace function donate_watch(p_kind text, p_code text, p_qty int) returns int
language plpgsql security definer set search_path = public as $$
declare c watch_calls; v int; have int; pts int;
begin
  if auth.uid() is null or is_admin() then raise exception 'غير مسموح'; end if;
  if p_qty is null or p_qty < 1 or p_qty > 100000 then raise exception 'كمية غير صحيحة'; end if;
  select * into c from watch_calls where status = 'open' and now() < ends_at order by id desc limit 1;
  if not found then raise exception 'لا يوجد نداء مفتوح من حرس الليل'; end if;
  v := watch_value(p_kind, p_code);
  if v is null then raise exception 'حرس الليل لا يقبل هذا'; end if;
  if p_kind = 'res' then
    perform add_resources(auth.uid(),
      case when p_code = 'wood' then -p_qty else 0 end, case when p_code = 'iron' then -p_qty else 0 end,
      case when p_code = 'grain' then -p_qty else 0 end, case when p_code = 'horses' then -p_qty else 0 end);
  else
    select coalesce(quantity, 0) into have from armies where user_id = auth.uid() and unit = p_code for update;
    if coalesce(have, 0) < p_qty then raise exception 'لا تملك هذا العدد من الجنود'; end if;
    update armies set quantity = quantity - p_qty where user_id = auth.uid() and unit = p_code;
  end if;
  pts := v * p_qty;
  insert into watch_gifts (call_id, user_id, points) values (c.id, auth.uid(), pts)
    on conflict (call_id, user_id) do update set points = watch_gifts.points + pts;
  return pts;
end $$;
grant execute on function donate_watch(text, text, int) to authenticated;

select 'تم تجهيز نداء حرس الليل' as "النتيجة";
