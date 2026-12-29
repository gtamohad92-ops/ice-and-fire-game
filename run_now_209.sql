-- الحامية الملكية: الملك يرسل جنوداً إلى أي قلعة تملكها عائلته، فينضمون إلى حرسها ولا يعودون إليه
create table if not exists royal_garrison (castle_id int not null references castles(id) on delete cascade, unit text not null references units(code),
  qty bigint not null default 0, primary key (castle_id, unit));
create table if not exists royal_garrison_log (id bigserial primary key, castle_id int references castles(id) on delete set null, castle_name text,
  king_id uuid references profiles(id) on delete set null, king_name text, kind text not null default 'send', units jsonb, def bigint, created_at timestamptz not null default now());
alter table royal_garrison enable row level security;
alter table royal_garrison_log enable row level security;
revoke all on royal_garrison, royal_garrison_log from anon, authenticated;

create or replace function royal_garrison_def(p_castle int) returns bigint language sql stable security definer set search_path = public as $$
  select coalesce(sum(g.qty * u.defense), 0)::bigint from royal_garrison g join units u on u.code = g.unit where g.castle_id = p_castle $$;

-- حرس القلعة = حرس العائلة + الحامية الملكية (وضعف ما بعد غارة المرتزقة يشملهما)
create or replace function castle_guard(p_castle int) returns bigint
language sql stable security definer set search_path = public as $$
  select (((case when castle_is_seat(p_castle) then gs('castle_seat_guard') else gs('castle_guard') end) + royal_garrison_def(p_castle))
    * case when (select merc_weak_until from castles where id = p_castle) > now() then (100 - gs('merc_weak_pct')) / 100.0 else 1 end)::bigint $$;

create or replace function king_send_troops(p_castle int, p_units jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare me profiles; c castles; k text; q bigint; have bigint; d bigint := 0; sent jsonb := '{}'::jsonb;
begin
  perform assert_open();
  select * into me from profiles where id = auth.uid();
  if me.id is null or me.id is distinct from king_id() then raise exception 'إرسال الحامية الملكية للملك وحده'; end if;
  select * into c from castles where id = p_castle for update;
  if not found then raise exception 'القلعة غير موجودة'; end if;
  if c.owner_family is distinct from me.family_code then raise exception 'لا ترسل الحامية الملكية إلا إلى قلاع عائلتك'; end if;
  for k in select jsonb_object_keys(coalesce(p_units, '{}'::jsonb)) loop
    q := greatest(coalesce((p_units ->> k)::bigint, 0), 0);
    if q = 0 then continue; end if;
    if not kw_unit_ok(k) or not exists (select 1 from units where code = k) then raise exception 'لا تُرسل هذه الوحدة إلى الحامية'; end if;
    select quantity into have from armies where user_id = me.id and unit = k for update;
    if coalesce(have, 0) < q then raise exception 'لا تملك هذا العدد من %', (select name_ar from units where code = k); end if;
    update armies set quantity = quantity - q where user_id = me.id and unit = k;
    insert into royal_garrison (castle_id, unit, qty) values (c.id, k, q) on conflict (castle_id, unit) do update set qty = royal_garrison.qty + excluded.qty;
    d := d + q * (select defense from units where code = k);
    sent := sent || jsonb_build_object(k, q);
  end loop;
  if sent = '{}'::jsonb then raise exception 'اختر جنوداً لإرسالهم'; end if;
  insert into royal_garrison_log (castle_id, castle_name, king_id, king_name, kind, units, def) values (c.id, c.name_ar, me.id, me.username, 'send', sent, d);
  insert into news (body, kind) values (case when me.gender = 'f' then 'أرسلت الملكة ' else 'أرسل الملك ' end || 'جنوداً إلى الحامية الملكية في ' || c.name_ar, 'castle');
  return json_build_object('def', d, 'total', royal_garrison_def(c.id));
end $$;
grant execute on function king_send_troops(int, jsonb) to authenticated;

-- إذا سقطت القلعة في يد عائلة أخرى تسقط الحامية الملكية معها
create or replace function royal_garrison_fall() returns trigger language plpgsql security definer set search_path = public as $$
declare d bigint; u jsonb; k uuid := king_id();
begin
  if new.owner_family is distinct from old.owner_family and exists (select 1 from royal_garrison where castle_id = new.id) then
    d := royal_garrison_def(new.id);
    select jsonb_object_agg(unit, qty) into u from royal_garrison where castle_id = new.id;
    delete from royal_garrison where castle_id = new.id;
    insert into royal_garrison_log (castle_id, castle_name, king_id, king_name, kind, units, def) values (new.id, new.name_ar, k, (select username from profiles where id = k), 'fall', u, d);
    insert into news (body, kind) values ('سقطت الحامية الملكية في ' || new.name_ar || ' مع سقوط القلعة', 'castle');
    if k is not null then perform maester_letter(k, 'سقطت ' || new.name_ar || ' في يد عائلة أخرى، وسقطت معها الحامية الملكية التي أرسلتها إليها.'); end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_royal_garrison_fall on castles;
create trigger trg_royal_garrison_fall after update of owner_family on castles for each row execute function royal_garrison_fall();

-- للجميع: قوة الحامية الملكية في كل قلعة
create or replace function royal_garrisons() returns json language sql stable security definer set search_path = public as $$
  select coalesce(json_object_agg(castle_id, d), '{}'::json) from (select castle_id, royal_garrison_def(castle_id) d from royal_garrison group by castle_id) x where d > 0 $$;
grant execute on function royal_garrisons() to anon, authenticated;

-- للملك: جيشه المتاح للإرسال
create or replace function king_send_army() returns json language sql stable security definer set search_path = public as $$
  select case when auth.uid() = king_id() then (select coalesce(json_agg(json_build_object('unit', a.unit, 'name', u.name_ar, 'qty', a.quantity, 'def', u.defense) order by u.sort), '[]'::json)
    from armies a join units u on u.code = a.unit where a.user_id = auth.uid() and a.quantity > 0 and kw_unit_ok(a.unit)) end $$;
grant execute on function king_send_army() to authenticated;

-- للمايستر
create or replace function admin_royal_garrisons() returns json language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  return json_build_object(
    'now', (select coalesce(json_agg(json_build_object('castle_id', c.id, 'castle', c.name_ar, 'family_code', c.owner_family, 'def', royal_garrison_def(c.id),
        'units', (select json_object_agg(u.name_ar, g.qty) from royal_garrison g join units u on u.code = g.unit where g.castle_id = c.id)) order by royal_garrison_def(c.id) desc), '[]'::json)
      from castles c where exists (select 1 from royal_garrison g where g.castle_id = c.id)),
    'log', (select coalesce(json_agg(json_build_object('kind', l.kind, 'castle', l.castle_name, 'king', l.king_name, 'def', l.def, 'at', l.created_at,
        'units', (select json_object_agg(coalesce(u.name_ar, e.key), e.value) from jsonb_each(l.units) e left join units u on u.code = e.key)) order by l.id desc), '[]'::json)
      from (select * from royal_garrison_log order by id desc limit 100) l));
end $$;
grant execute on function admin_royal_garrisons() to authenticated;

select 'تم' as "الحامية الملكية";
