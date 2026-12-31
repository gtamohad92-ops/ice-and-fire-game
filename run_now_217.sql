-- عهد الأمان: حماية يشتريها اللاعب من السوق. لا يُهاجَم ولا يهاجم. ومن نقضه خسر ثمنه ومُنع من عهد جديد وأُعلن نقضه
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('peace_on', 1, 'عهد الأمان مفعّل (1 نعم، 0 لا)', 'peace', 1, 0, 1),
  ('peace_price_12', 245, 'عهد الأمان: ثمن 12 ساعة (نجوم)', 'peace', 2, 0, 1000000),
  ('peace_price_24', 441, 'عهد الأمان: ثمن 24 ساعة (نجوم)', 'peace', 3, 0, 1000000),
  ('peace_cool_h', 24, 'عهد الأمان: ساعات الانتظار بعد انتهاء العهد قبل عهد جديد', 'peace', 4, 0, 720),
  ('peace_break_cool_h', 72, 'عهد الأمان: ساعات المنع من عهد جديد لمن نقض عهده', 'peace', 5, 0, 720),
  ('peace_break_tag_h', 48, 'عهد الأمان: ساعات بقاء وسم «ناقض العهد» على بطاقته', 'peace', 6, 0, 720)
on conflict (key) do nothing;

create table if not exists peace_pacts (
  id bigserial primary key,
  user_id uuid not null references profiles(id) on delete cascade,
  hours int not null, price bigint not null,
  started_at timestamptz not null default now(), ends_at timestamptz not null,
  status text not null default 'active' check (status in ('active', 'expired', 'broken', 'revoked')),
  ended_at timestamptz);
create index if not exists peace_pacts_u on peace_pacts (user_id, id desc);
create index if not exists peace_pacts_s on peace_pacts (status, ends_at);
alter table peace_pacts enable row level security;
revoke all on peace_pacts from anon, authenticated;

-- صيغة المدة بالعربية الصحيحة: ساعة، ساعتان، 3 ساعات، 11 ساعة
create or replace function ar_count(n int, one text, two text, few text, many text) returns text language sql immutable as $$
  select case when n = 1 then one when n = 2 then two when n % 100 between 3 and 10 then n || ' ' || few else n || ' ' || many end $$;
create or replace function wait_txt(p timestamptz) returns text language sql stable as $$
  select case when m >= 60 then ar_count(m / 60, 'ساعة', 'ساعتين', 'ساعات', 'ساعة')
      || case when m % 60 > 0 then ' و' || ar_count(m % 60, 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة') else '' end
    else ar_count(greatest(m, 1), 'دقيقة', 'دقيقتين', 'دقائق', 'دقيقة') end
  from (select ceil(extract(epoch from (p - now())) / 60)::int m) z $$;

create or replace function peace_until(p_user uuid) returns timestamptz language sql stable security definer set search_path = public as $$
  select max(ends_at) from peace_pacts where user_id = p_user and status = 'active' and ends_at > now() $$;

-- ما يمنع شراء العهد: هجوم في الطريق إليه، أو حملة هو فيها
create or replace function peace_block(p_user uuid) returns text language sql stable security definer set search_path = public as $$
  select case
    when exists (select 1 from campaigns cp join castles c on c.id = cp.castle_id where cp.status = 'gathering' and c.holder_id = p_user)
      then 'حملة تحتشد الآن على قلعتك، فلا يُختم لك عهد حتى تنتهي'
    when exists (select 1 from merc_attacks where target = p_user and status = 'coming')
      then 'مرتزقة في طريقهم إليك، فلا يُختم لك عهد حتى تنتهي غارتهم'
    when exists (select 1 from threats t join castles c on c.region = t.region where t.status = 'warned' and c.holder_id = p_user)
      then 'تهديد قائم على منطقة قلعتك، فلا يُختم لك عهد حتى ينتهي'
    when exists (select 1 from campaign_members m join campaigns cp on cp.id = m.campaign_id where m.user_id = p_user and m.status = 'joined' and cp.status = 'gathering')
      then 'أنت في حملة قائمة، فلا يُختم لك عهد حتى تنتهي'
  end $$;

-- متى يستطيع أن يختم عهداً جديداً
create or replace function peace_next(p_user uuid) returns timestamptz language sql stable security definer set search_path = public as $$
  select case when p.status = 'broken' then p.ended_at + make_interval(hours => gs('peace_break_cool_h')::int)
              else coalesce(p.ended_at, p.ends_at) + make_interval(hours => gs('peace_cool_h')::int) end
  from (select * from peace_pacts where user_id = p_user and status <> 'active' order by id desc limit 1) p $$;

create or replace function peace_state() returns json language plpgsql stable security definer set search_path = public as $$
declare u uuid := auth.uid(); a peace_pacts; nx timestamptz;
begin
  if u is null then return null; end if;
  select * into a from peace_pacts where user_id = u and status = 'active' and ends_at > now() order by id desc limit 1;
  nx := peace_next(u);
  return json_build_object('on', gs('peace_on') = 1, 'p12', gs('peace_price_12'), 'p24', gs('peace_price_24'),
    'cool_h', gs('peace_cool_h'), 'break_cool_h', gs('peace_break_cool_h'), 'tag_h', gs('peace_break_tag_h'),
    'active', case when a.id is null then null else json_build_object('hours', a.hours, 'started_at', a.started_at, 'ends_at', a.ends_at) end,
    'next_at', case when nx > now() then nx end,
    'block', peace_block(u));
end $$;

-- للجميع: من تحت العهد الآن، ومن نقض عهده قريباً (للبطاقات وقوائم الأهداف)
create or replace function peace_public() returns json language sql stable security definer set search_path = public as $$
  select json_build_object(
    'active', coalesce((select json_object_agg(user_id, e) from (select user_id, max(ends_at) e from peace_pacts where status = 'active' and ends_at > now() group by user_id) z), '{}'::json),
    'broke', coalesce((select json_object_agg(user_id, e) from (select user_id, max(ended_at) + make_interval(hours => gs('peace_break_tag_h')::int) e from peace_pacts
       where status = 'broken' and ended_at > now() - make_interval(hours => gs('peace_break_tag_h')::int) group by user_id) z), '{}'::json)) $$;

create or replace function peace_buy(p_hours int) returns json language plpgsql security definer set search_path = public as $$
declare me profiles; pr bigint; nx timestamptz; b text; e timestamptz;
begin
  perform assert_open(true);
  if gs('peace_on') <> 1 then raise exception 'عهد الأمان متوقف الآن'; end if;
  if p_hours not in (12, 24) then raise exception 'اختر مدة العهد'; end if;
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  if peace_until(me.id) is not null then raise exception 'أنت تحت عهد الأمان الآن'; end if;
  nx := peace_next(me.id);
  if nx > now() then raise exception 'تستطيع أن تختم عهداً جديداً بعد %', wait_txt(nx); end if;
  b := peace_block(me.id); if b is not null then raise exception '%', b; end if;
  pr := gs('peace_price_' || p_hours)::bigint;
  if me.treasury_stars < pr then raise exception 'خزينتك لا تكفي'; end if;
  update profiles set treasury_stars = treasury_stars - pr where id = me.id;
  e := now() + make_interval(hours => p_hours);
  insert into peace_pacts (user_id, hours, price, ends_at) values (me.id, p_hours, pr, e);
  perform maester_letter(me.id, '§peace:' || json_build_object('k', 'buy', 'hours', p_hours, 'price', pr, 'ends_at', e,
    'break_h', gs('peace_break_cool_h'), 'cool_h', gs('peace_cool_h'))::text);
  return json_build_object('ends_at', e, 'price', pr, 'hours', p_hours);
end $$;

-- نقض العهد: يسقط فوراً، ولا يُرد ثمنه، ويُمنع من عهد جديد، ويُعلن في الأخبار
create or replace function peace_break() returns json language plpgsql security definer set search_path = public as $$
declare me profiles; a peace_pacts;
begin
  select * into me from profiles where id = auth.uid();
  if not found then raise exception 'غير مسموح'; end if;
  select * into a from peace_pacts where user_id = me.id and status = 'active' and ends_at > now() order by id desc limit 1 for update;
  if not found then raise exception 'لست تحت عهد الأمان'; end if;
  update peace_pacts set status = 'broken', ended_at = now() where id = a.id;
  insert into news (body, kind) values ('نقض ' || me.username || ' عهد الأمان قبل انتهائه، وعاد إلى ساحة القتال', 'peace');
  perform maester_letter(me.id, '§peace:' || json_build_object('k', 'broke', 'hours', a.hours, 'price', a.price,
    'next_at', now() + make_interval(hours => gs('peace_break_cool_h')::int), 'break_h', gs('peace_break_cool_h'), 'tag_h', gs('peace_break_tag_h'))::text);
  return json_build_object('next_at', now() + make_interval(hours => gs('peace_break_cool_h')::int));
end $$;

-- انتهاء العهد في موعده
create or replace function peace_tick() returns void language plpgsql security definer set search_path = public as $$
declare a peace_pacts;
begin
  for a in select * from peace_pacts where status = 'active' and ends_at <= now() order by id for update skip locked loop
    update peace_pacts set status = 'expired', ended_at = a.ends_at where id = a.id;
    perform maester_letter(a.user_id, '§peace:' || json_build_object('k', 'end', 'hours', a.hours, 'cool_h', gs('peace_cool_h'),
      'next_at', a.ends_at + make_interval(hours => gs('peace_cool_h')::int))::text);
  end loop;
end $$;

-- المايستر: كل العهود، وله أن يُسقط عهداً
create or replace function admin_peace() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object(
    'active', coalesce((select json_agg(json_build_object('id', a.id, 'user_id', a.user_id, 'name', p.username, 'family', p.family_code, 'hours', a.hours, 'price', a.price,
        'started_at', a.started_at, 'ends_at', a.ends_at) order by a.ends_at) from peace_pacts a join profiles p on p.id = a.user_id where a.status = 'active' and a.ends_at > now()), '[]'::json),
    'hist', coalesce((select json_agg(x order by x.id desc) from (select a.id, a.user_id, p.username name, p.family_code family, a.hours, a.price, a.started_at, a.ends_at, a.status, a.ended_at
        from peace_pacts a join profiles p on p.id = a.user_id where not (a.status = 'active' and a.ends_at > now()) order by a.id desc limit 150) x), '[]'::json),
    'stats', json_build_object(
      'bought', (select count(*) from peace_pacts where started_at > now() - interval '7 days'),
      'broken', (select count(*) from peace_pacts where status = 'broken' and ended_at > now() - interval '7 days'),
      'income', (select coalesce(sum(price), 0) from peace_pacts where started_at > now() - interval '7 days')));
end $$;
create or replace function admin_peace_revoke(p_id bigint) returns void language plpgsql security definer set search_path = public as $$
declare a peace_pacts;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  update peace_pacts set status = 'revoked', ended_at = now() where id = p_id and status = 'active' returning * into a;
  if a.id is null then raise exception 'هذا العهد غير قائم'; end if;
  perform maester_letter(a.user_id, '§peace:' || json_build_object('k', 'revoked', 'hours', a.hours)::text);
end $$;

grant execute on function peace_state(), peace_public(), peace_buy(int), peace_break(), admin_peace(), admin_peace_revoke(bigint) to authenticated;
revoke execute on function peace_tick(), peace_block(uuid), peace_next(uuid) from public, anon, authenticated;

-- المنع: لا يُهاجَم صاحب العهد، ومن هاجم وهو تحت العهد يُسأل أولاً (PEACE_BREAK) فإن قبل سقط عهده
create or replace function peace_target_err(p_user uuid) returns void language plpgsql stable security definer set search_path = public as $$
declare e timestamptz := peace_until(p_user); nm text;
begin
  if e is null then return; end if;
  select username into nm from profiles where id = p_user;
  raise exception 'عهد الأمان يحمي % الآن، وينتهي بعد %', coalesce(nm, 'هذا اللاعب'), wait_txt(e);
end $$;

create or replace function battles_peace() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or new.attacker_id is distinct from auth.uid() then return new; end if;
  if new.defender_id is not null then perform peace_target_err(new.defender_id); end if;
  if peace_until(new.attacker_id) is not null then raise exception 'PEACE_BREAK'; end if;
  return new;
end $$;
drop trigger if exists battles_peace on battles;
create trigger battles_peace before insert on battles for each row execute function battles_peace();

create or replace function campaigns_peace() returns trigger language plpgsql security definer set search_path = public as $$
declare h uuid;
begin
  if auth.uid() is null or new.leader_id is distinct from auth.uid() then return new; end if;
  select holder_id into h from castles where id = new.castle_id;
  if h is not null then perform peace_target_err(h); end if;
  if peace_until(new.leader_id) is not null then raise exception 'PEACE_BREAK'; end if;
  return new;
end $$;
drop trigger if exists campaigns_peace on campaigns;
create trigger campaigns_peace before insert on campaigns for each row execute function campaigns_peace();

create or replace function campaign_members_peace() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'joined' and new.user_id = auth.uid() and (tg_op = 'INSERT' or old.status is distinct from 'joined')
     and peace_until(new.user_id) is not null then raise exception 'PEACE_BREAK'; end if;
  return new;
end $$;
drop trigger if exists campaign_members_peace on campaign_members;
create trigger campaign_members_peace before insert or update on campaign_members for each row execute function campaign_members_peace();

create or replace function merc_attacks_peace() returns trigger language plpgsql security definer set search_path = public as $$
begin perform peace_target_err(new.target); return new; end $$;
drop trigger if exists merc_attacks_peace on merc_attacks;
create trigger merc_attacks_peace before insert on merc_attacks for each row execute function merc_attacks_peace();

-- التهديدات لا تصيب قلعة صاحبها تحت العهد
do $$ declare src text; nsrc text;
begin
  src := pg_get_functiondef('public.resolve_threats()'::regprocedure);
  if position('peace_until' in src) > 0 then return; end if;
  nsrc := regexp_replace(src, 'where cs\.region = t\.region and not p\.is_admin', 'where cs.region = t.region and not p.is_admin and peace_until(p.id) is null');
  if nsrc = src then raise exception 'لم أجد موضع التعديل في التهديدات'; end if;
  execute nsrc;
end $$;

-- الانتهاء التلقائي مع التحديث الدوري
do $$ declare src text;
begin
  src := pg_get_functiondef('public.system_tick()'::regprocedure);
  if position('peace_tick' in src) = 0 then
    src := regexp_replace(src, 'end\s*\$function\$\s*$', '  begin perform peace_tick(); exception when others then insert into auto_event_errors (step, err) values (''peace_tick'', sqlerrm); end;' || E'\n' || 'end $function$');
    if position('peace_tick' in src) = 0 then raise exception 'لم يُعثر على موضع التحديث التلقائي'; end if;
    execute src;
  end if;
end $$;

select 'تم' as "عهد الأمان",
  case when position('peace_until' in pg_get_functiondef('public.resolve_threats()'::regprocedure)) > 0 then 'تم' else 'لا' end as "التهديدات",
  case when position('peace_tick' in pg_get_functiondef('public.system_tick()'::regprocedure)) > 0 then 'تم' else 'لا' end as "الانتهاء التلقائي";
