-- ===== الأسرى والفدية =====
create table if not exists captures (
  id bigserial primary key, captor uuid not null references profiles(id) on delete cascade, owner uuid not null references profiles(id) on delete cascade,
  battle_id bigint, units jsonb not null, n int not null, value bigint not null, ransom bigint not null,
  status text not null default 'held', created_at timestamptz not null default now(), deadline timestamptz not null, decide_until timestamptz not null,
  warned boolean not null default false, closed_at timestamptz, paid bigint not null default 0, note text);
create index if not exists cap_captor on captures (captor, status);
create index if not exists cap_owner on captures (owner, status);
create index if not exists cap_status on captures (status, decide_until);
alter table captures enable row level security;

insert into game_settings (key, value, label, grp, sort, min_v, max_v) values
  ('prison_on', 1, 'الأسر يعمل (1 نعم، 0 موقوف)', 'prison', 1, 0, 1),
  ('prison_pct', 20, 'نسبة الأسر من خسائر الخاسر (%)', 'prison', 2, 0, 100),
  ('prison_ransom_pct', 50, 'الفدية من ثمن الوحدة في السوق (%)', 'prison', 3, 1, 500),
  ('prison_hours', 48, 'مهلة دفع الفدية (ساعات)', 'prison', 4, 1, 720),
  ('prison_decide_hours', 48, 'مهلة الآسر للقرار بعد انتهاء الفدية (ساعات)', 'prison', 5, 1, 720),
  ('prison_release_pct', 25, 'ما يدفعه التاج للآسر عند إطلاق السراح (% من القيمة)', 'prison', 6, 0, 100),
  ('prison_watch_res', 1, 'خشب وحبوب لكل أسير يُرسل إلى حرس الليل', 'prison', 7, 0, 100),
  ('prison_cap', 100, 'أكثر عدد للأسرى عند اللاعب', 'prison', 8, 1, 100000),
  ('prison_pair_max', 3, 'لا أسر إن تجاوزت المعارك بين لاعبين هذا العدد في اليوم', 'prison', 9, 1, 100)
on conflict (key) do nothing;

create or replace function cap_text(p_units jsonb) returns text language sql stable security definer set search_path = public as $$
  select coalesce(string_agg(e.value || ' من ' || u.name_ar, '، ' order by u.price_stars desc), '') from jsonb_each_text(p_units) e join units u on u.code = e.key $$;

create or replace function cap_letter(p_to uuid, p_k text, c captures, p_other uuid, p_text text) returns void
language plpgsql security definer set search_path = public as $$
declare o profiles; fn text;
begin
  select * into o from profiles where id = p_other;
  select name_ar into fn from families where code = (select family_code from profiles where id = c.captor);
  perform maester_letter(p_to, '§cap:' || json_build_object('k', p_k, 'id', c.id, 'units', c.units, 'ransom', c.ransom, 'other', o.username,
    'family', (select family_code from profiles where id = c.captor), 'prison', 'سجن ' || coalesce(fn, (select username from profiles where id = c.captor)),
    'text', p_text)::text);
end $$;

create or replace function cap_return(c captures) returns void language plpgsql security definer set search_path = public as $$
declare e record;
begin
  for e in select key, value::int v from jsonb_each_text(c.units) loop
    insert into armies (user_id, unit, quantity) values (c.owner, e.key, e.v) on conflict (user_id, unit) do update set quantity = armies.quantity + e.v;
  end loop;
end $$;

-- الأسر بعد كل معركة بين لاعبين
create or replace function battles_capture() returns trigger language plpgsql security definer set search_path = public as $$
declare win uuid; los uuid; loss jsonb; u jsonb := '{}'; e record; q int; tot int := 0; val bigint := 0; room int; c captures; pa profiles; pb profiles; nb int;
begin
  if gs('prison_on') <> 1 or new.attacker_id is null or new.defender_id is null then return new; end if;
  select * into pa from profiles where id = new.attacker_id; select * into pb from profiles where id = new.defender_id;
  if pa.is_admin or pb.is_admin or (pa.family_code is not null and pa.family_code = pb.family_code) then return new; end if;
  select count(*) into nb from battles where created_at > now() - interval '1 day' and ((attacker_id = new.attacker_id and defender_id = new.defender_id) or (attacker_id = new.defender_id and defender_id = new.attacker_id));
  if nb > gs('prison_pair_max') then return new; end if;
  if new.attacker_won then win := new.attacker_id; los := new.defender_id; loss := new.defender_losses;
  else win := new.defender_id; los := new.attacker_id; loss := new.attacker_losses; end if;
  room := gs('prison_cap')::int - coalesce((select sum(n) from captures where captor = win and status = 'held'), 0);
  if room <= 0 or loss is null then return new; end if;
  for e in select l.key, l.value::int v, un.price_stars p from jsonb_each_text(loss) l join units un on un.code = l.key
      where l.key not in ('spies', 'watchmen', 'siege', 'dragon') order by un.price_stars desc loop
    q := least(floor(e.v * gs('prison_pct') / 100)::int, room - tot);
    if q > 0 then u := u || jsonb_build_object(e.key, q); tot := tot + q; val := val + q * e.p; end if;
    exit when tot >= room;
  end loop;
  if tot = 0 then return new; end if;
  insert into captures (captor, owner, battle_id, units, n, value, ransom, deadline, decide_until)
    values (win, los, new.id, u, tot, val, greatest(1, floor(val * gs('prison_ransom_pct') / 100)),
      now() + make_interval(hours => gs('prison_hours')::int), now() + make_interval(hours => (gs('prison_hours') + gs('prison_decide_hours'))::int))
    returning * into c;
  perform cap_letter(los, 'taken', c, win, 'وقع بعض رجالك في الأسر بعد معركتك أمام ' || (select username from profiles where id = win) ||
    '. فديتهم ' || c.ransom || ' نجمة. إن لم تُدفع خلال ' || gs('prison_hours')::int || ' ساعة، صار أمرهم بيد آسرهم.');
  perform cap_letter(win, 'held', c, los, 'أسرت ' || c.n || ' من رجال ' || (select username from profiles where id = los) ||
    ' بعد المعركة، وهم الآن في سجنك. فإن دفع فديتهم (' || c.ransom || ' نجمة) صارت لك وعادوا إليه.');
  return new;
end $$;
drop trigger if exists trg_battles_capture on battles;
create trigger trg_battles_capture after insert on battles for each row execute function battles_capture();

-- اللاعب
create or replace function prison_info() returns json language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null then return null; end if;
  perform resolve_captures();
  return json_build_object('on', gs('prison_on') = 1, 'cap', gs('prison_cap'), 'release_pct', gs('prison_release_pct'), 'watch_res', gs('prison_watch_res'),
    'treasury', (select treasury_stars from profiles where id = me),
    'held_n', (select coalesce(sum(n), 0) from captures where captor = me and status = 'held'),
    'mine', (select coalesce(json_agg(json_build_object('id', c.id, 'units', c.units, 'n', c.n, 'ransom', c.ransom, 'deadline', c.deadline, 'by', p.username, 'family', p.family_code) order by c.deadline), '[]'::json)
      from captures c join profiles p on p.id = c.captor where c.owner = me and c.status = 'held' and c.deadline > now()),
    'jail', (select coalesce(json_agg(json_build_object('id', c.id, 'units', c.units, 'n', c.n, 'ransom', c.ransom, 'value', c.value, 'deadline', c.deadline, 'decide_until', c.decide_until,
        'expired', c.deadline <= now(), 'of', p.username, 'family', p.family_code) order by c.deadline), '[]'::json)
      from captures c join profiles p on p.id = c.owner where c.captor = me and c.status = 'held'),
    'past', (select coalesce(json_agg(x order by x.closed_at desc), '[]'::json) from (
      select c.id, c.status, c.closed_at, c.n, c.paid, (c.captor = me) as captor, case when c.captor = me then po.username else pc.username end as other
      from captures c join profiles pc on pc.id = c.captor join profiles po on po.id = c.owner
      where (c.captor = me or c.owner = me) and c.status <> 'held' order by c.closed_at desc limit 15) x));
end $$;

create or replace function capture_pay(p_id bigint) returns void language plpgsql security definer set search_path = public as $$
declare c captures; me profiles;
begin
  perform assert_open();
  select * into c from captures where id = p_id and owner = auth.uid() for update;
  if not found or c.status <> 'held' then raise exception 'لا أسرى هنا'; end if;
  if c.deadline <= now() then raise exception 'انتهت مهلة الفدية، وصار أمرهم بيد آسرهم'; end if;
  select * into me from profiles where id = c.owner for update;
  if me.treasury_stars < c.ransom then raise exception 'خزينتك لا تكفي للفدية'; end if;
  update profiles set treasury_stars = treasury_stars - c.ransom where id = c.owner;
  update profiles set treasury_stars = treasury_stars + c.ransom where id = c.captor;
  update captures set status = 'ransomed', paid = c.ransom, closed_at = now() where id = c.id;
  perform cap_return(c);
  perform cap_letter(c.captor, 'paid', c, c.owner, 'دفع ' || me.username || ' فدية رجاله، فأُضيفت ' || c.ransom || ' نجمة إلى خزينتك، وعادوا إليه.');
end $$;

create or replace function capture_leave(p_id bigint) returns void language plpgsql security definer set search_path = public as $$
declare c captures;
begin
  select * into c from captures where id = p_id and owner = auth.uid() for update;
  if not found or c.status <> 'held' or c.deadline <= now() then raise exception 'لا أسرى هنا'; end if;
  update captures set deadline = now(), decide_until = now() + make_interval(hours => gs('prison_decide_hours')::int) where id = c.id returning * into c;
  perform cap_letter(c.captor, 'left', c, c.owner, (select username from profiles where id = c.owner) || ' لن يدفع فدية رجاله، فصار أمرهم بيدك: أطلق سراحهم، أو أرسلهم إلى حرس الليل.');
end $$;

create or replace function capture_decide(p_id bigint, p_watch boolean, p_auto boolean default false) returns void language plpgsql security definer set search_path = public as $$
declare c captures; pay bigint; r int;
begin
  if p_auto then select * into c from captures where id = p_id for update;
  else select * into c from captures where id = p_id and captor = auth.uid() for update; end if;
  if not found or c.status <> 'held' then raise exception 'لا أسرى هنا'; end if;
  if c.deadline > now() then raise exception 'لم تنته مهلة الفدية بعد'; end if;
  if p_auto and c.decide_until > now() then raise exception 'غير مسموح'; end if;
  if p_watch then
    r := c.n * gs('prison_watch_res')::int;
    if r > 0 then perform add_resources(c.captor, r, 0, r, 0); end if;
    update captures set status = 'watch', closed_at = now(), note = case when p_auto then 'تلقائياً' end where id = c.id;
    perform cap_letter(c.captor, 'watch', c, c.owner, 'أُرسل أسرى ' || (select username from profiles where id = c.owner) || ' إلى حرس الليل' || case when p_auto then ' بعد انتهاء مهلتك' else '' end ||
      case when r > 0 then '، وبعث إليك الحرس ' || r || ' خشبة و' || r || ' كيس حبوب شكراً.' else '.' end);
    perform cap_letter(c.owner, 'lost', c, c.captor, 'لم تُدفع فدية رجالك، فأرسلهم ' || (select username from profiles where id = c.captor) || ' إلى حرس الليل، ولن يعودوا.');
  else
    pay := floor(c.value * gs('prison_release_pct') / 100);
    update profiles set treasury_stars = treasury_stars + pay where id = c.captor;
    update captures set status = 'released', paid = pay, closed_at = now() where id = c.id;
    perform cap_return(c);
    perform cap_letter(c.captor, 'released', c, c.owner, 'أطلقت سراح أسرى ' || (select username from profiles where id = c.owner) || '، ودفع لك التاج ' || pay || ' نجمة.');
    perform cap_letter(c.owner, 'back', c, c.captor, 'أطلق ' || (select username from profiles where id = c.captor) || ' سراح رجالك، فعادوا إلى جيشك.');
  end if;
end $$;

create or replace function resolve_captures() returns void language plpgsql security definer set search_path = public as $$
declare c captures;
begin
  for c in select * from captures where status = 'held' and not warned and deadline > now() and deadline <= now() + interval '6 hours' for update skip locked loop
    update captures set warned = true where id = c.id;
    perform cap_letter(c.owner, 'warn', c, c.captor, 'بقيت أقل من 6 ساعات على انتهاء مهلة فدية رجالك عند ' || (select username from profiles where id = c.captor) || '.');
  end loop;
  for c in select * from captures where status = 'held' and decide_until <= now() for update skip locked loop
    perform capture_decide(c.id, true, true);
  end loop;
end $$;

do $$ declare src text;
begin
  src := pg_get_functiondef('auto_events'::regproc);
  if position('resolve_captures' in src) = 0 then
    src := replace(src, 'perform resolve_campaigns();', 'perform resolve_campaigns();' || chr(10) || '  perform resolve_captures();');
    execute src;
  end if;
end $$;

-- المايستر
create or replace function admin_prisons() returns json language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  perform resolve_captures();
  return json_build_object('on', gs('prison_on') = 1,
    'held_n', (select coalesce(sum(n), 0) from captures where status = 'held'),
    'held_value', (select coalesce(sum(ransom), 0) from captures where status = 'held'),
    'ransom_paid', (select coalesce(sum(paid), 0) from captures where status = 'ransomed'),
    'crown_paid', (select coalesce(sum(paid), 0) from captures where status = 'released'),
    'watch_n', (select coalesce(sum(n), 0) from captures where status = 'watch'),
    'rows', (select coalesce(json_agg(json_build_object('id', c.id, 'status', c.status, 'units', c.units, 'n', c.n, 'ransom', c.ransom, 'value', c.value, 'paid', c.paid,
        'created_at', c.created_at, 'deadline', c.deadline, 'decide_until', c.decide_until, 'closed_at', c.closed_at, 'note', c.note, 'battle_id', c.battle_id,
        'captor', c.captor, 'captor_name', pc.username, 'captor_family', pc.family_code, 'owner', c.owner, 'owner_name', po.username, 'owner_family', po.family_code)
        order by (c.status = 'held') desc, coalesce(c.closed_at, c.created_at) desc), '[]'::json)
      from (select * from captures order by id desc limit 400) c join profiles pc on pc.id = c.captor join profiles po on po.id = c.owner),
    'top', (select coalesce(json_agg(t order by t.n desc), '[]'::json) from (select p.username, p.family_code, sum(c.n) n, count(*) times,
        coalesce(sum(c.paid) filter (where c.status = 'ransomed'), 0) earned from captures c join profiles p on p.id = c.captor group by p.id, p.username, p.family_code order by 3 desc limit 15) t),
    'payers', (select coalesce(json_agg(t order by t.paid desc), '[]'::json) from (select p.username, p.family_code, sum(c.paid) paid, count(*) times
        from captures c join profiles p on p.id = c.owner where c.status = 'ransomed' group by p.id, p.username, p.family_code order by 3 desc limit 15) t),
    'pairs', (select coalesce(json_agg(t), '[]'::json) from (select pa.username a, pb.username b, count(*) n from battles bt
        join profiles pa on pa.id = least(bt.attacker_id, bt.defender_id) join profiles pb on pb.id = greatest(bt.attacker_id, bt.defender_id)
        where bt.created_at > now() - interval '1 day' and bt.attacker_id is not null and bt.defender_id is not null
        group by pa.username, pb.username having count(*) > gs('prison_pair_max')) t),
    'letters', (select coalesce(json_agg(json_build_object('id', d.id, 'at', d.created_at, 'to_name', p.username, 'body', d.body) order by d.id desc), '[]'::json)
      from (select * from direct_messages where body like '§cap:%' order by id desc limit 150) d join profiles p on p.id = d.to_id));
end $$;

create or replace function admin_capture_action(p_id bigint, p_action text) returns void language plpgsql security definer set search_path = public as $$
declare c captures;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_action in ('on', 'off') then update game_settings set value = case when p_action = 'on' then 1 else 0 end where key = 'prison_on'; return; end if;
  select * into c from captures where id = p_id for update;
  if not found or c.status <> 'held' then raise exception 'الأسرى غير محتجزين'; end if;
  if p_action = 'free' then
    update captures set status = 'freed', closed_at = now(), note = 'أطلقهم المايستر' where id = c.id;
    perform cap_return(c);
    perform cap_letter(c.owner, 'back', c, c.captor, 'أمر المايستر الأكبر بإطلاق سراح رجالك من سجن ' || (select username from profiles where id = c.captor) || '، فعادوا إلى جيشك.');
    perform cap_letter(c.captor, 'freed', c, c.owner, 'أمر المايستر الأكبر بإطلاق سراح أسرى ' || (select username from profiles where id = c.owner) || ' من سجنك.');
  elsif p_action = 'watch' then
    update captures set status = 'watch', closed_at = now(), note = 'أرسلهم المايستر' where id = c.id;
    perform cap_letter(c.owner, 'lost', c, c.captor, 'أمر المايستر الأكبر بإرسال رجالك الأسرى إلى حرس الليل، ولن يعودوا.');
    perform cap_letter(c.captor, 'freed', c, c.owner, 'أمر المايستر الأكبر بإرسال أسرى ' || (select username from profiles where id = c.owner) || ' إلى حرس الليل.');
  else raise exception 'أمر غير معروف'; end if;
end $$;

-- التنبيهات: إضافة الأسر إلى تنبيهات المايستر
create or replace function admin_chat_new() returns json
language plpgsql stable security definer set search_path = public as $$
declare base timestamptz; m uuid := maester_id();
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  select seen_at into base from admin_seen where k = 'chat_base';
  base := coalesce(base, now());
  return json_build_object(
    'threads', (select coalesce(json_agg(json_build_object('a', x.a, 'b', x.b, 'n', x.n)), '[]'::json) from (
      select least(d.from_id, d.to_id) a, greatest(d.from_id, d.to_id) b, count(*) n
      from direct_messages d left join admin_seen s on s.k = 'dm:' || least(d.from_id, d.to_id) || ':' || greatest(d.from_id, d.to_id)
      where d.created_at > base and d.created_at > coalesce(s.seen_at, base) and (m is null or (d.from_id <> m and d.to_id <> m))
      group by 1, 2) x),
    'allies', (select coalesce(json_agg(json_build_object('family_code', y.f, 'n', y.n)), '[]'::json) from (
      select a.family_code f, count(*) n from alliance_messages a left join admin_seen s on s.k = 'ally:' || a.family_code
      where a.created_at > base and a.created_at > coalesce(s.seen_at, base) and a.user_id is not null
      group by 1) y),
    'tourney', (select count(*) from tourney_entries e where e.created_at > greatest(base, coalesce((select seen_at from admin_seen where k = 'tourney'), base))),
    'bank', (select count(*) from bank_deposits d, lateral (select greatest(base, coalesce((select seen_at from admin_seen where k = 'bank'), base)) t) z
      where d.created_at > z.t or (d.closed_at > z.t and d.status in ('claimed', 'withdrawn'))),
    'prison', (select count(*) from captures c, lateral (select greatest(base, coalesce((select seen_at from admin_seen where k = 'prison'), base)) t) z
      where c.created_at > z.t or (c.closed_at > z.t and c.status = 'ransomed')));
end $$;

create or replace function admin_chat_seen(p_kind text, p_a text, p_b text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_k text;
begin
  if not is_admin() then raise exception 'غير مصرح'; end if;
  if p_kind = 'dm' then v_k := 'dm:' || least(p_a::uuid, p_b::uuid) || ':' || greatest(p_a::uuid, p_b::uuid);
  elsif p_kind = 'ally' then v_k := 'ally:' || p_a;
  elsif p_kind in ('tourney', 'bank', 'prison') then v_k := p_kind;
  elsif p_kind = 'all' then
    insert into admin_seen (k, seen_at) values ('chat_base', now()) on conflict (k) do update set seen_at = now();
    delete from admin_seen where k like 'dm:%' or k like 'ally:%' or k in ('tourney', 'bank', 'prison');
    return;
  else raise exception 'غير معروف'; end if;
  insert into admin_seen (k, seen_at) values (v_k, now()) on conflict (k) do update set seen_at = now();
end $$;

grant execute on function prison_info(), capture_pay(bigint), capture_leave(bigint), capture_decide(bigint, boolean, boolean), admin_prisons(), admin_capture_action(bigint, text), admin_chat_new(), admin_chat_seen(text, text, text) to authenticated;
revoke execute on function capture_decide(bigint, boolean, boolean) from public;
grant execute on function capture_decide(bigint, boolean, boolean) to authenticated;
select 'تم' as "الأسرى والفدية";
