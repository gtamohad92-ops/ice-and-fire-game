-- شغّل هذا الملف كاملاً مرة واحدة (تخفيضات الخزانة الملكية)
-- الخطوة 25: تخفيضات الخزانة الملكية
-- الجدول الثابت: أول كل شهر 15% لثلاثة أيام، ويوم 15 من كل شهر 20% ليومين

alter table messages add column if not exists sender text not null default 'maester';

create table if not exists market_sales (
  id bigserial primary key,
  slot date not null unique,
  percent int not null check (percent between 10 and 25),
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null,
  created_at timestamptz not null default now()
);
alter table market_sales enable row level security;
drop policy if exists "sales readable" on market_sales;
create policy "sales readable" on market_sales for select to authenticated using (true);
grant select on market_sales to authenticated;

-- التخفيض الجاري الآن (إن وُجد)
create or replace function active_sale() returns table(percent int, ends_at timestamptz)
language sql security definer stable set search_path = public as $$
  select s.percent, s.ends_at from market_sales s where now() between s.starts_at and s.ends_at order by s.starts_at desc limit 1
$$;
grant execute on function active_sale() to authenticated;

-- إطلاق التخفيض في موعده (المايستر فقط)
create or replace function launch_sale(p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare d date := (now() at time zone 'Asia/Muscat')::date; s date; pct int; days int;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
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

-- الشراء يطبق التخفيض الجاري
create or replace function buy_units(p_unit text, p_qty int) returns bigint
language plpgsql security definer set search_path = public as $$
declare u units; cost bigint; have int; bal bigint; pct int;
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
  update profiles set treasury_stars = treasury_stars - cost where id = auth.uid();
  insert into armies (user_id, unit, quantity) values (auth.uid(), p_unit, p_qty)
  on conflict (user_id, unit) do update set quantity = armies.quantity + p_qty;
  return bal - cost;
end $$;
grant execute on function buy_units(text, int) to authenticated;
