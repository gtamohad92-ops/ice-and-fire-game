-- الإقطاعيات: خمسة مستويات، ونفوذ يومي ونفوذ ترقية، والبيع للتاج مفتوح بلا حد يومي
insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('sell_open', 1, 'البيع للتاج مفتوح بلا حد يومي (1 نعم، 0 يعمل الحد اليومي)', 'estates', 9, 0, 1),
  ('est_inf_day', 1, 'نفوذ الجمع اليومي لكل مستوى (المستوى × هذا الرقم، مرة في اليوم لكل إقطاعية)', 'estates', 20, 0, 100),
  ('est_inf_up2', 5, 'نفوذ الترقية إلى المستوى 2', 'estates', 21, 0, 1000),
  ('est_inf_up3', 10, 'نفوذ الترقية إلى المستوى 3', 'estates', 22, 0, 1000),
  ('est_inf_up4', 20, 'نفوذ الترقية إلى المستوى 4', 'estates', 23, 0, 1000),
  ('est_inf_up5', 30, 'نفوذ الترقية إلى المستوى 5', 'estates', 24, 0, 1000)
on conflict (key) do nothing;

alter table estate_types add column if not exists r4 numeric;
alter table estate_types add column if not exists r5 numeric;
update estate_types set r4 = 7, r5 = 10 where kind in ('wood', 'grain') and r4 is null;
update estate_types set r4 = 4, r5 = 6 where kind = 'iron' and r4 is null;
update estate_types set r4 = 0.5, r5 = 1 where kind = 'horses' and r4 is null;
alter table estates add column if not exists inf_day date;

-- ثمن الترقية: إلى 2 = الثمن، إلى 3 = ضعفه، إلى 4 = أربعة أضعافه، إلى 5 = ستة أضعافه
create or replace function est_up_cost(t estate_types, lv int) returns bigint language sql immutable as $$
  select t.price * case lv when 1 then 1 when 2 then 2 when 3 then 4 when 4 then 6 else 0 end $$;

create or replace function est_rate(t estate_types, lv int) returns numeric language sql immutable as $$
  select case lv when 1 then t.r1 when 2 then t.r2 when 3 then t.r3 when 4 then coalesce(t.r4, t.r3) else coalesce(t.r5, t.r4, t.r3) end $$;

create or replace function estate_upgrade(p_kind text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles; e estates; t estate_types; cost bigint; inf bigint;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  select * into e from estates where user_id = me.id and kind = p_kind for update;
  if not found then raise exception 'لا تملك هذه الإقطاعية'; end if;
  if e.level >= 5 then raise exception 'بلغت الإقطاعية أعلى مستوى'; end if;
  select * into t from estate_types where kind = p_kind;
  cost := est_up_cost(t, e.level);
  if me.treasury_stars < cost then raise exception 'خزينتك لا تكفي'; end if;
  update profiles set treasury_stars = treasury_stars - cost where id = me.id;
  update estates set acc = est_now(e), acc_at = now(), level = level + 1 where id = e.id;
  insert into estate_log (user_id, kind, body, stars) values (me.id, 'upgrade', 'رقّى «' || e.name || '» إلى المستوى ' || (e.level + 1), cost);
  inf := coalesce(gs('est_inf_up' || (e.level + 1)), 0)::bigint;
  if inf > 0 then perform inf_tag('estate', e.name); update profiles set influence = influence + inf where id = me.id; end if;
end $$;

create or replace function estate_collect(p_kind text) returns json language plpgsql security definer set search_path = public as $$
declare e estates; t estate_types; a numeric; n int; inf bigint;
begin
  perform assert_open();
  select * into e from estates where user_id = auth.uid() and kind = p_kind for update;
  if not found then raise exception 'لا تملك هذه الإقطاعية'; end if;
  select * into t from estate_types where kind = p_kind;
  a := est_now(e); n := floor(a)::int;
  if n < 1 then raise exception 'لم تكتمل وحدة بعد'; end if;
  update estates set acc = a - n, acc_at = now() where id = e.id;
  perform add_resources(e.user_id, case when t.res = 'wood' then n else 0 end, case when t.res = 'iron' then n else 0 end, case when t.res = 'grain' then n else 0 end, case when t.res = 'horses' then n else 0 end);
  insert into estate_log (user_id, kind, body, res, qty) values (e.user_id, 'collect', 'جمع ' || est_res_ar(t.res, n) || ' من «' || e.name || '»', t.res, n);
  if e.inf_day is distinct from muscat_today() then
    inf := (e.level * gs('est_inf_day'))::bigint;
    update estates set inf_day = muscat_today() where id = e.id;
    if inf > 0 and not (select is_admin or banned from profiles where id = e.user_id) then
      perform inf_tag('estate', e.name); update profiles set influence = influence + inf where id = e.user_id;
    end if;
  end if;
  return json_build_object('n', n, 'res', t.res);
end $$;

create or replace function estate_sell(p_res text, p_qty integer) returns bigint language plpgsql security definer set search_path = public as $$
declare me profiles; lft numeric; pay bigint; have int;
begin
  perform assert_open();
  if p_res not in ('wood', 'grain', 'iron', 'horses') or coalesce(p_qty, 0) < 1 then raise exception 'كمية غير صحيحة'; end if;
  select * into me from profiles where id = auth.uid() for update;
  if not found or me.is_admin or me.banned then raise exception 'غير مسموح'; end if;
  select case p_res when 'wood' then wood when 'iron' then iron when 'grain' then grain else horses end into have from player_resources where user_id = me.id for update;
  if coalesce(have, 0) < p_qty then raise exception 'لا تملك هذه الكمية، عندك %', est_res_ar(p_res, coalesce(have, 0)); end if;
  if coalesce(gs('sell_open'), 0) <> 1 then
    lft := gs('sell_cap_' || p_res) - coalesce((select sum(qty) from estate_log where user_id = me.id and kind = 'sell' and res = p_res and created_at > now() - interval '1 day'), 0);
    if p_qty > lft then raise exception 'بقي لك اليوم أن تبيع %', est_res_ar(p_res, greatest(lft, 0)::int); end if;
  end if;
  perform add_resources(me.id, case when p_res = 'wood' then -p_qty else 0 end, case when p_res = 'iron' then -p_qty else 0 end, case when p_res = 'grain' then -p_qty else 0 end, case when p_res = 'horses' then -p_qty else 0 end);
  pay := (p_qty * sell_price(p_res))::bigint;
  update profiles set treasury_stars = treasury_stars + pay where id = me.id;
  insert into estate_log (user_id, kind, body, stars, res, qty) values (me.id, 'sell', 'باع ' || est_res_ar(p_res, p_qty) || ' للتاج', pay, p_res, p_qty);
  perform maester_letter(me.id, '§sale:' || json_build_object('res', p_res, 'qty', p_qty, 'stars', pay, 'treasury', (select treasury_stars from profiles where id = me.id))::text);
  return pay;
end $$;

create or replace function estates_info() returns json language plpgsql stable security definer set search_path = public as $$
declare me profiles; op boolean := coalesce(gs('sell_open'), 0) = 1;
begin
  select * into me from profiles where id = auth.uid();
  if not found then return null; end if;
  return json_build_object('on', gs('est_on') = 1, 'treasury', me.treasury_stars, 'rename', gs('est_rename'), 'sell_open', op,
    'ok', now() - me.created_at >= make_interval(days => gs('est_min_days')::int), 'min_days', gs('est_min_days'), 'cap_days', gs('est_cap_days'),
    'res', (select json_build_object('wood', coalesce(r.wood, 0), 'iron', coalesce(r.iron, 0), 'grain', coalesce(r.grain, 0), 'horses', coalesce(r.horses, 0)) from (select 1) x left join player_resources r on r.user_id = me.id),
    'types', (select json_agg(json_build_object('kind', t.kind, 'title', t.title, 'res', t.res, 'price', t.price,
       'rates', json_build_array(est_rate(t, 1), est_rate(t, 2), est_rate(t, 3), est_rate(t, 4), est_rate(t, 5)),
       'up', json_build_array(est_up_cost(t, 1), est_up_cost(t, 2), est_up_cost(t, 3), est_up_cost(t, 4)),
       'mine', (select json_build_object('id', e.id, 'name', e.name, 'level', e.level, 'ready', floor(est_now(e))::int, 'acc', round(est_now(e), 3), 'cap', est_cap(t, e.level), 'rate', est_rate(t, e.level),
           'next_at', case when est_now(e) >= est_cap(t, e.level) then null else now() + make_interval(secs => ((floor(est_now(e)) + 1 - est_now(e)) / est_rate(t, e.level) * 86400)::double precision) end,
           'full', est_now(e) >= est_cap(t, e.level)) from estates e where e.user_id = me.id and e.kind = t.kind)) order by t.sort) from estate_types t),
    'sell', (select json_object_agg(r, json_build_object('price', sell_price(r), 'cap', case when op then null else gs('sell_cap_' || r) end,
       'left', case when op then null else greatest(0, gs('sell_cap_' || r) - coalesce((select sum(qty) from estate_log l where l.user_id = me.id and l.kind = 'sell' and l.res = r and l.created_at > now() - interval '1 day'), 0)) end))
       from unnest(array['wood', 'grain', 'iron', 'horses']) r));
end $$;

select kind, r1, r2, r3, r4, r5, price, est_up_cost(t, 1) as "إلى 2", est_up_cost(t, 2) as "إلى 3", est_up_cost(t, 3) as "إلى 4", est_up_cost(t, 4) as "إلى 5" from estate_types t order by sort;
