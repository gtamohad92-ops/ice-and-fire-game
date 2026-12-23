-- ===== البنك الحديدي في براڤوس =====
create table if not exists bank_deposits (
  id bigserial primary key, user_id uuid not null references profiles(id) on delete cascade,
  amount bigint not null check (amount > 0), days int not null, rate numeric not null,
  created_at timestamptz not null default now(), matures_at timestamptz not null,
  status text not null default 'active', profit bigint not null default 0, closed_at timestamptz);
create index if not exists bank_dep_user on bank_deposits (user_id, status);
create index if not exists bank_dep_status on bank_deposits (status, matures_at);
alter table bank_deposits enable row level security;
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('bank_open', 1, 'البنك مفتوح (1 مفتوح، 0 مغلق)', 'bank', 1, 0, 1),
  ('bank_rate_1', 1, 'ربح وديعة يوم واحد (%)', 'bank', 2, 0, 100),
  ('bank_rate_3', 3, 'ربح وديعة 3 أيام (%)', 'bank', 3, 0, 100),
  ('bank_rate_7', 7, 'ربح وديعة 7 أيام (%)', 'bank', 4, 0, 100),
  ('bank_min', 49, 'أقل مبلغ للإيداع (نجوم)', 'bank', 5, 1, 1000000),
  ('bank_max', 14700, 'أكثر مبلغ للوديعة الواحدة (نجوم)', 'bank', 6, 1, 10000000),
  ('bank_max_active', 3, 'أكثر عدد للودائع القائمة للاعب', 'bank', 7, 1, 20)
on conflict (key) do nothing;

create or replace function bank_rate(p_days int) returns numeric language sql stable security definer set search_path = public as $$
  select case p_days when 1 then gs('bank_rate_1') when 3 then gs('bank_rate_3') when 7 then gs('bank_rate_7') end $$;

create or replace function bank_info() returns json
language plpgsql stable security definer set search_path = public as $$
declare me profiles;
begin
  select * into me from profiles where id = auth.uid();
  if not found then return null; end if;
  return json_build_object('open', gs('bank_open') = 1, 'min', gs('bank_min'), 'max', gs('bank_max'), 'max_active', gs('bank_max_active'),
    'rates', json_build_object('1', gs('bank_rate_1'), '3', gs('bank_rate_3'), '7', gs('bank_rate_7')), 'treasury', me.treasury_stars,
    'list', (select coalesce(json_agg(json_build_object('id', d.id, 'amount', d.amount, 'days', d.days, 'rate', d.rate, 'created_at', d.created_at,
        'matures_at', d.matures_at, 'status', d.status, 'profit', d.profit, 'closed_at', d.closed_at, 'ready', d.matures_at <= now(),
        'expected', floor(d.amount * d.rate / 100)) order by (d.status = 'active') desc, d.id desc), '[]'::json)
      from (select * from bank_deposits where user_id = me.id order by id desc limit 40) d));
end $$;

create or replace function bank_deposit(p_amount bigint, p_days int) returns void
language plpgsql security definer set search_path = public as $$
declare me profiles; rt numeric;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  if gs('bank_open') <> 1 then raise exception 'أبواب البنك الحديدي مغلقة الآن'; end if;
  rt := bank_rate(p_days);
  if rt is null then raise exception 'اختر مدة الوديعة'; end if;
  if p_amount < gs('bank_min') then raise exception 'أقل وديعة % نجمة', gs('bank_min')::bigint; end if;
  if p_amount > gs('bank_max') then raise exception 'أكثر وديعة % نجمة', gs('bank_max')::bigint; end if;
  if (select count(*) from bank_deposits where user_id = me.id and status = 'active') >= gs('bank_max_active') then
    raise exception 'لك % ودائع قائمة، وهي الحد', gs('bank_max_active')::int; end if;
  if me.treasury_stars < p_amount then raise exception 'خزينتك لا تكفي'; end if;
  update profiles set treasury_stars = treasury_stars - p_amount where id = me.id;
  insert into bank_deposits (user_id, amount, days, rate, matures_at) values (me.id, p_amount, p_days, rt, now() + make_interval(days => p_days));
end $$;

create or replace function bank_claim(p_id bigint) returns json
language plpgsql security definer set search_path = public as $$
declare d bank_deposits; pr bigint := 0;
begin
  select * into d from bank_deposits where id = p_id and user_id = auth.uid() for update;
  if not found or d.status <> 'active' then raise exception 'الوديعة غير موجودة'; end if;
  if d.matures_at <= now() then pr := floor(d.amount * d.rate / 100); end if;
  update bank_deposits set status = case when pr > 0 or d.matures_at <= now() then 'claimed' else 'withdrawn' end, profit = pr, closed_at = now() where id = d.id;
  update profiles set treasury_stars = treasury_stars + d.amount + pr where id = d.user_id;
  return json_build_object('amount', d.amount, 'profit', pr, 'early', d.matures_at > now());
end $$;

-- المايستر
create or replace function admin_bank_overview() returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object('open', gs('bank_open') = 1,
    'active_sum', (select coalesce(sum(amount), 0) from bank_deposits where status = 'active'),
    'profit_paid', (select coalesce(sum(profit), 0) from bank_deposits where status = 'claimed'),
    'depositors', (select count(distinct user_id) from bank_deposits where status = 'active'),
    'today', (select count(*) from bank_deposits where status = 'active' and matures_at < now() + interval '1 day'),
    'rates', json_build_object('1', gs('bank_rate_1'), '3', gs('bank_rate_3'), '7', gs('bank_rate_7')));
end $$;

create or replace function admin_bank_players() returns table (user_id uuid, username text, family_code text, active_sum bigint, active_n bigint, profit_sum bigint, total_n bigint, nearest timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select p.id, p.username, p.family_code,
    coalesce(sum(d.amount) filter (where d.status = 'active'), 0)::bigint, count(*) filter (where d.status = 'active'),
    coalesce(sum(d.profit), 0)::bigint, count(*), min(d.matures_at) filter (where d.status = 'active')
  from bank_deposits d join profiles p on p.id = d.user_id group by p.id, p.username, p.family_code
  order by 4 desc, 6 desc;
end $$;

create or replace function admin_bank_deposits(p_user uuid default null) returns table (id bigint, user_id uuid, username text, family_code text, amount bigint, days int, rate numeric,
  created_at timestamptz, matures_at timestamptz, status text, profit bigint, closed_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return query select d.id, d.user_id, p.username, p.family_code, d.amount, d.days, d.rate, d.created_at, d.matures_at, d.status, d.profit, d.closed_at
  from bank_deposits d join profiles p on p.id = d.user_id where p_user is null or d.user_id = p_user
  order by greatest(d.created_at, coalesce(d.closed_at, d.created_at)) desc limit 500;
end $$;

create or replace function admin_bank_cancel(p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare d bank_deposits;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select * into d from bank_deposits where id = p_id for update;
  if not found or d.status <> 'active' then raise exception 'الوديعة غير قائمة'; end if;
  update bank_deposits set status = 'cancelled', closed_at = now() where id = d.id;
  update profiles set treasury_stars = treasury_stars + d.amount where id = d.user_id;
  perform maester_letter(d.user_id, 'أُلغيت وديعتك في البنك الحديدي، ورُدّ إلى خزينتك أصلها: ' || d.amount || ' نجمة.');
end $$;

create or replace function admin_bank_toggle(p_open boolean) returns void language plpgsql security definer set search_path = public as $$
begin if not is_admin() then raise exception 'غير مصرح'; end if; update game_settings set value = case when p_open then 1 else 0 end where key = 'bank_open'; end $$;

grant execute on function bank_info(), bank_deposit(bigint, int), bank_claim(bigint), admin_bank_overview(), admin_bank_players(), admin_bank_deposits(uuid), admin_bank_cancel(bigint), admin_bank_toggle(boolean) to authenticated;
select 'تم' as "البنك الحديدي";
